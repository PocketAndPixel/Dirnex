import DirnexCore
import Foundation

/// The words of Get Info's Image and Audio tabs for several files, and of the report when their job ends
/// (PLAN.md §M46 ▸ Slice 8). Whole sentences, each with its counts, as every other string here.
enum MetadataBatchText {
    // MARK: - Reading

    static func readingPhotos(_ done: Int, of total: Int) -> String {
        String(
            localized: "Reading photo \(done) of \(total)…",
            comment: "Get Info's Image tab for several photos, while they are read. %1$lld of %2$lld."
        )
    }

    static func readingSongs(_ done: Int, of total: Int) -> String {
        String(
            localized: "Reading song \(done) of \(total)…",
            comment: "Get Info's Audio tab for several songs, while they are read. %1$lld of %2$lld."
        )
    }

    /// "Changes 37 of the 40 marked items.", for a tab that changes part of the selection.
    static func changes(_ count: Int, of marked: Int) -> String {
        String(
            localized: "Changes \(count) of the \(marked) marked items.",
            comment: """
            Get Info's Image or Audio tab when only some of the marked items are photos or songs it can \
            change. %1$lld is how many it changes, %2$lld how many are marked.
            """
        )
    }

    static var noPhotos: String {
        String(
            localized: """
            None of the marked items can be changed here. Get Info changes the date taken and the place of \
            JPEG, HEIC, PNG and TIFF photos on this Mac.
            """,
            comment: "Get Info's Image tab for several items, when none of them turned out to be a photo it can change."
        )
    }

    static var noSongs: String {
        String(
            localized: """
            None of the marked items can be changed here. Get Info changes the tags of FLAC, MP3 and M4A songs \
            on this Mac.
            """,
            comment: "Get Info's Audio tab for several items, when none of them turned out to be a song it can change."
        )
    }

    // MARK: - The date taken

    static var earliestLabel: String {
        String(
            localized: "Earliest:",
            comment: "Get Info's Image tab for several photos: the label of the earliest photo's new date."
        )
    }

    static var later: String {
        String(
            localized: "Later",
            comment: "Get Info's Image tab for several photos: moves every date taken later by the amount beside it."
        )
    }

    static var earlier: String {
        String(
            localized: "Earlier",
            comment: "Get Info's Image tab for several photos: moves every date taken earlier by the amount beside it."
        )
    }

    static var days: String {
        String(
            localized: "d",
            comment: "Get Info's Image tab for several photos: after the field with the number of days to move by."
        )
    }

    static var hours: String {
        String(
            localized: "h",
            comment: "Get Info's Image tab for several photos: after the field with the number of hours to move by."
        )
    }

    static var minutes: String {
        String(
            localized: "min",
            comment: "Get Info's Image tab for several photos: after the field with the number of minutes to move by."
        )
    }

    static var seconds: String {
        String(
            localized: "s",
            comment: "Get Info's Image tab for several photos: after the field with the number of seconds to move by."
        )
    }

    /// The first item of the zone and place pop-ups, which leaves each photo's own.
    static var keepEach: String {
        String(
            localized: "Keep each photo’s",
            comment: "Get Info's Image tab for several photos: the pop-up item that leaves each one's zone or place."
        )
    }

    static var timeZoneLabel: String {
        String(
            localized: "Time zone:",
            comment: "Field label: a time zone, an FTP server's clock or a photo's date taken."
        )
    }

    static func range(earliest: String, latest: String) -> String {
        String(
            localized: """
            Every date taken moves by the same amount. The earliest photo was taken \(earliest), the latest \
            \(latest).
            """,
            comment: "Get Info's Image tab for several photos. %1$@ and %2$@ are dates and times, as read."
        )
    }

    static func undated(_ count: Int) -> String {
        String(
            localized: "\(count) photos have no date taken and keep none.",
            comment: "Get Info's Image tab for several photos: how many have no date taken. Plural."
        )
    }

    /// A shift that takes `name`'s date taken out of the calendar, in the tab and in the report.
    static func outOfRange(name: String) -> String {
        String(
            localized: "This would move the date “\(name)” was taken outside the years 1 to 9999.",
            comment: "Get Info's Image tab for several photos, when the shift goes too far. %@ is a photo's name."
        )
    }

    static var wholeNumbers: String {
        String(
            localized: "Whole numbers only",
            comment: "Get Info's Audio tab, beside a track or a disc whose field holds text that is not a number."
        )
    }

    // MARK: - The place

    static var setTo: String {
        String(
            localized: "Set to",
            comment: "Get Info's Image tab for several photos: the place item that gives each the place beside it."
        )
    }

    static var removeFromEvery: String {
        String(
            localized: "Remove from every photo",
            comment: "Get Info's Image tab for several photos: the place item that takes each photo's place away."
        )
    }

    static func placed(_ count: Int) -> String {
        String(
            localized: "\(count) of these photos have a place.",
            comment: "Get Info's Image tab for several photos: how many have a place. Plural."
        )
    }

    // MARK: - Songs

    static var mixed: String {
        String(
            localized: "Mixed",
            comment: "Get Info's Audio tab for several songs: placeholder of a field holding different values."
        )
    }

    static var trackCountLabel: String {
        String(
            localized: "Track count:",
            comment: "Get Info's Audio tab for several songs: the label of the number of tracks on the disc."
        )
    }

    static var trackCountHint: String {
        String(
            localized: "Set where a song has a track number",
            comment: "Get Info's Audio tab for several songs, beside the track count: songs with no number keep none."
        )
    }

    static var songsNote: String {
        String(
            localized: """
            A ticked field is set on every song, and cleared where it is empty; an unticked one keeps each \
            song’s own. Typing in a field ticks it.
            """,
            comment: "Get Info's Audio tab for several songs: how the checkbox before each field works."
        )
    }

    // MARK: - Save

    static var withoutUndoTitle: String {
        String(
            localized: "Change these files without Undo?",
            comment: "Get Info's question before changing more photos and songs than Undo can keep."
        )
    }

    static func withoutUndoDetail(files: Int, size: String) -> String {
        String(
            localized: """
            Undo keeps the old copy of each file this change writes, and can’t keep that much: \(files) files, \
            \(size) in all. This change can’t be undone.
            """,
            comment: "Get Info's question before a change Undo cannot keep. %1$lld counts files, %2$@ is their size."
        )
    }

    static var changeWithoutUndo: String {
        String(
            localized: "Change Without Undo",
            comment: "Get Info's question before a change Undo cannot keep: the button that changes the files."
        )
    }

    // MARK: - The report

    /// The alert's title and text for a finished batch, `nil` when every file it wrote can be put back.
    static func report(_ outcome: MetadataBatchOutcome) -> (title: String, detail: String)? {
        var paragraphs: [String] = []
        if let first = outcome.failures.first {
            let sentence = sentence(for: first)
            paragraphs.append(
                outcome.failures.count == 1
                    ? sentence
                    : String(
                        localized: "\(outcome.failures.count) items couldn’t be changed: \(sentence)",
                        comment: "Recursive apply failure line; %1$lld is the count, %2$@ the first reason."
                    )
            )
        }
        if !outcome.withoutUndo.isEmpty {
            paragraphs.append(String(
                localized: """
                Undo can’t put back \(outcome.withoutUndo.count) of the changed files: there was no room to \
                keep their old copies.
                """,
                comment: "Report after changing several photos and songs. %lld is a count of files. Plural."
            ))
        }
        guard !paragraphs.isEmpty else { return nil }
        let title = outcome.failures.isEmpty
            ? String(
                localized: "Some changes can’t be undone",
                comment: "Report title after changing several photos and songs, when some can't be put back."
            )
            : String(
                localized: "Some items couldn’t be changed",
                comment: "Multi-selection attributes failure title."
            )
        return (title, paragraphs.joined(separator: "\n\n"))
    }

    /// Why one file was not changed, in a photo's or a song's words.
    static func sentence(for failure: MetadataBatchOutcome.Failure) -> String {
        let name = failure.path.lastComponent
        return switch failure.reason {
        case let .photo(reason): PhotoSaveText.sentence(for: reason, name: name)
        case let .sound(reason): SoundSaveText.sentence(for: reason, name: name)
        case .dateOutOfRange: outOfRange(name: name)
        }
    }

    /// Whether `failure` is the system refusing a write, which a missing Full Disk Access grant can be.
    static func isWriteRefusal(_ failure: MetadataBatchOutcome.Failure) -> Bool {
        switch failure.reason {
        case .photo(.failed), .sound(.failed): true
        default: false
        }
    }
}
