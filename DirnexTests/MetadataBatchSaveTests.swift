import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Get Info's Audio tab for several songs, and the one job Save hands the queue for photos and songs
/// alike (PLAN.md §M46 ▸ Slice 8, the app pass): the fields' boxes and "Mixed", the Modified date the
/// job keeps, a batch Undo cannot keep, and the report. What the job writes is the core's
/// (`MetadataBatchJobTests`). The tabs and the photos are in `MetadataBatchEditingTests`.
@MainActor
@Suite("Get Info edits several songs, and Save queues the job")
struct MetadataBatchSaveTests {
    // MARK: - Songs

    @Test(
        "A field the songs share shows its value, one they differ in shows Mixed, and typing ticks it"
    )
    func songs() async throws {
        let folder = try MetadataBatchSheet.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, MetadataBatchSheet.marked)
        try await MetadataBatchSheet.read(controller)
        let editor = try #require(controller.soundEditor)

        #expect(editor.albumArtistField.stringValue == "Various Examples")
        #expect(editor.albumArtistField.placeholderString == nil)
        #expect(editor.genreField.stringValue.isEmpty)
        #expect(editor.genreField.placeholderString == MetadataBatchText.mixed)
        #expect(
            editor.commentView.string.isEmpty && editor.commentView.placeholder == MetadataBatchText.mixed
        )
        #expect(editor.boxes.values.allSatisfy { $0.state == .off } && editor.edit.isEmpty)

        MetadataBatchSheet.type("A Made-Up Album", into: editor.albumField, of: editor)
        #expect(editor.isTicked(.album) && editor.edit.fields == [.album])
        #expect(editor.edit.values.album == "A Made-Up Album")
        #expect(controller.saveButton?.isEnabled == true)
        #expect(controller.metadataPlan()?.files.map(\.name) == ["song.flac", "song.mp3"])

        MetadataBatchSheet.type("twelve", into: editor.trackCountField, of: editor)
        #expect(!editor.isValid && controller.saveButton?.isEnabled == false)
        #expect(editor.trackCountNote.stringValue == MetadataBatchText.wholeNumbers)
        try #require(editor.boxes[.trackCount]).performClick(nil)
        #expect(editor.isValid && editor.trackCountField.stringValue.isEmpty)
        #expect(editor.trackCountNote.stringValue == MetadataBatchText.trackCountHint)

        // Ticked and empty clears the tag on every song; unticked puts the field back as read.
        let genre = try #require(editor.boxes[.genre])
        genre.performClick(nil)
        #expect(editor.edit.fields == [.album, .genre])
        #expect(
            editor.genreField.placeholderString == nil,
            "a ticked empty field clears, so it is not Mixed"
        )
        MetadataBatchSheet.type("Jazz", into: editor.genreField, of: editor)
        genre.performClick(nil)
        #expect(editor.genreField.stringValue.isEmpty && editor.edit.fields == [.album])
        #expect(editor.genreField.placeholderString == MetadataBatchText.mixed)
    }

    @Test("An empty comment draws its placeholder, and stops once it holds text")
    func placeholderDrawn() throws {
        let view = CaptionTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        view.drawsBackground = true
        func pixels() throws -> Data {
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            return try #require(rep.tiffRepresentation)
        }
        let empty = try pixels()
        view.placeholder = MetadataBatchText.mixed
        let hinted = try pixels()
        #expect(hinted != empty)
        view.string = "x"
        view.string = ""
        #expect(try pixels() == hinted, "emptied again, the placeholder is back")
        view.placeholder = nil
        #expect(try pixels() == empty)
    }

    // MARK: - Save

    @Test(
        "Save hands the queue one job over the photos and songs it changes, with the Modified date it set"
    )
    func save() async throws {
        let folder = try MetadataBatchSheet.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, MetadataBatchSheet.marked)
        try await MetadataBatchSheet.read(controller)
        let photos = try #require(controller.photoEditor)
        let songs = try #require(controller.soundEditor)
        MetadataBatchSheet.type("1", into: photos.dayField, of: photos)
        MetadataBatchSheet.type("A Made-Up Album", into: songs.albumField, of: songs)
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let row = try #require(controller.dateRows.first { $0.kind == .modification })
        row.enable.state = .on
        row.picker.dateValue = modified

        var queued: [(job: MetadataBatchJob, files: [FileEntry])] = []
        var records: [UndoRecord] = []
        controller.enqueueMetadataBatch = { queued.append(($0, $1)) }
        controller.recordUndo = { records.append($0) }
        controller.saveAttributes(nil)

        let batch = try #require(queued.first)
        #expect(queued.count == 1 && records.count == 1, "the attributes' own record, and one job")
        #expect(
            batch.files.map(\.name) == [
                "Harbour.jpg",
                "song.flac",
                "Bridge.jpg",
                "undated.jpg",
                "song.mp3"
            ]
        )
        #expect(batch.job.photo == PhotoBatchEdit(shift: 86400))
        #expect(
            batch.job.sound?.fields == [.album] && batch.job.sound?.values.album == "A Made-Up Album"
        )
        #expect(batch.job.modified == modified && batch.job.keepsUndo)
        #expect(controller.metadataPlan() == nil, "queued once")

        // With no attributes changed, Save queues the job alone, and no date comes with it.
        let alone = try MetadataBatchSheet.controller(folder, MetadataBatchSheet.marked)
        try await MetadataBatchSheet.read(alone)
        let editor = try #require(alone.soundEditor)
        MetadataBatchSheet.type("Somebody Else", into: editor.artistField, of: editor)
        var jobs: [MetadataBatchJob] = []
        alone.enqueueMetadataBatch = { job, _ in jobs.append(job) }
        alone.recordUndo = { records.append($0) }
        alone.saveAttributes(nil)
        #expect(jobs.count == 1 && jobs.first?.modified == nil && jobs.first?.photo == nil)
        #expect(records.count == 1, "nothing of the attributes to journal")
    }

    @Test("A batch past what Undo keeps is a plan without Undo once agreed to")
    func withoutUndo() throws {
        let big = FileEntry(
            path: .local("/test/film.flac"), name: "film.flac", kind: .file,
            byteSize: 64 << 30, modificationDate: .now, creationDate: .now,
            isHidden: false, permissions: 0o644, inode: 0
        )
        var plan = MetadataBatchPlan(
            photo: nil,
            sound: SoundBatchEdit(fields: [.album]),
            files: [big]
        )
        #expect(!plan.canUndo && plan.job(modified: nil).keepsUndo)
        plan.keepsUndo = false
        #expect(!plan.job(modified: nil).keepsUndo)
        #expect(MetadataBatchPlan(photo: nil, sound: nil, files: [MetadataBatchSheet.small]).canUndo)
    }

    @Test("The queue counts the job as its own, and the report speaks only when something was left")
    func report() throws {
        let kind = FileOperation.Kind.metadataBatch(
            MetadataBatchJob(photo: PhotoBatchEdit(shift: 60), keepsUndo: true)
        )
        #expect(!BrowserWindowController.reportsToItsGesture(kind))
        #expect(!BrowserWindowController.isPack(kind))

        var outcome = MetadataBatchOutcome()
        outcome.changed = [.local("/test/a.jpg"), .local("/test/b.flac")]
        outcome.undated = [.local("/test/c.jpg")]
        #expect(MetadataBatchText.report(outcome) == nil, "a batch that went as asked says nothing")

        outcome.withoutUndo = [.local("/test/b.flac")]
        let unkept = try #require(MetadataBatchText.report(outcome))
        #expect(!unkept.detail.contains("\n\n"))

        let refused = MetadataBatchOutcome.Failure(
            path: .local("/test/d.jpg"),
            reason: .photo(.failed(.permissionDenied(.local("/test/d.jpg"))))
        )
        outcome.failures = [refused]
        let both = try #require(MetadataBatchText.report(outcome))
        #expect(both.title != unkept.title)
        #expect(both.detail.hasPrefix(MetadataBatchText.sentence(for: refused)))
        #expect(both.detail.hasSuffix(unkept.detail))
        #expect(MetadataBatchText.isWriteRefusal(refused))
        let late = MetadataBatchOutcome.Failure(path: .local("/test/e.jpg"), reason: .dateOutOfRange)
        #expect(!MetadataBatchText.isWriteRefusal(late))
        #expect(MetadataBatchText.sentence(for: late) == MetadataBatchText.outOfRange(name: "e.jpg"))
    }
}
