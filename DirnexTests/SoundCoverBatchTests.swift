import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// The cover row of Get Info's Audio tab for several songs (PLAN.md §M46 ▸ Slice 10, the app pass): its box
/// following the edit, and Save handing the queue the cover with the fields. What the job writes is the
/// core's (`SoundCoverSaveTests`).
@MainActor
@Suite("Get Info changes several songs' cover")
struct SoundCoverBatchTests {
    @Test(
        "The row starts as each song has it; a picture or Remove ticks it; unticked, the songs keep theirs"
    )
    func row() async throws {
        let folder = try MetadataBatchSheet.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, MetadataBatchSheet.marked)
        try await MetadataBatchSheet.read(controller)
        let editor = try #require(controller.soundEditor)
        let cover = editor.cover
        #expect(editor.coverBox.state == .off && editor.edit.isEmpty && editor.edit.cover == nil)
        #expect(cover.well.image == nil && cover.well.placeholder == SoundCoverText.eachSongsOwn)
        #expect(cover.removeButton.isEnabled, "every song's cover can be removed")
        #expect(
            cover.folder?.lastPathComponent == folder.lastPathComponent,
            "the first song's folder"
        )

        // Ticked with nothing taken, it asks for a picture, and goes back off when none is chosen.
        var asked = 0
        cover.askForFile = { answer in
            asked += 1
            answer(nil)
        }
        editor.coverBox.performClick(nil)
        #expect(asked == 1 && editor.coverBox.state == .off && editor.edit.isEmpty)
        #expect(controller.saveButton?.isEnabled == false)

        let front = folder.appending(path: "front.jpg")
        try SoundCoverEditingTests.picture(.jpeg, at: front)
        let jpeg = try SoundCover.taking(fileAt: front.path).get()
        cover.askForFile = { $0(front) }
        editor.coverBox.performClick(nil)
        try await SoundCoverEditingTests.until { cover.edit != nil }
        #expect(
            editor.coverBox.state == .on && editor.edit.cover == .set(jpeg) && editor.edit.fields.isEmpty
        )
        #expect(cover.well.image != nil && controller.saveButton?.isEnabled == true)
        #expect(controller.metadataPlan()?.files.map(\.name) == ["song.flac", "song.mp3"])

        cover.removeButton.performClick(nil)
        #expect(editor.coverBox.state == .on && editor.edit.cover == .remove)
        #expect(cover.well.image == nil && cover.well.placeholder == SoundCoverText.eachRemoved)
        #expect(!cover.removeButton.isEnabled)

        editor.coverBox.performClick(nil)
        #expect(editor.coverBox.state == .off && editor.edit.cover == nil && editor.edit.isEmpty)
        #expect(
            cover.well.placeholder == SoundCoverText.eachSongsOwn && cover.removeButton.isEnabled
        )
        #expect(controller.saveButton?.isEnabled == false)
    }

    @Test("Save hands the queue one job with the cover and the fields")
    func save() async throws {
        let folder = try MetadataBatchSheet.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, MetadataBatchSheet.marked)
        try await MetadataBatchSheet.read(controller)
        let editor = try #require(controller.soundEditor)
        let front = folder.appending(path: "front.png")
        try SoundCoverEditingTests.picture(.png, at: front)
        let png = try SoundCover.taking(fileAt: front.path).get()
        editor.cover.take(.file(front))
        try await SoundCoverEditingTests.until { editor.cover.edit != nil }
        MetadataBatchSheet.type("A Made-Up Album", into: editor.albumField, of: editor)

        var queued: [(job: MetadataBatchJob, files: [FileEntry])] = []
        controller.enqueueMetadataBatch = { queued.append(($0, $1)) }
        controller.recordUndo = { _ in }
        controller.saveAttributes(nil)

        let batch = try #require(queued.first)
        #expect(queued.count == 1 && batch.files.map(\.name) == ["song.flac", "song.mp3"])
        #expect(batch.job.sound?.cover == .set(png) && batch.job.sound?.fields == [.album])
        #expect(batch.job.photo == nil)
    }
}
