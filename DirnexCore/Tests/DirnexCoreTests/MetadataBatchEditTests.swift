import Foundation
import Testing

@testable import DirnexCore

/// What a change to several photos or songs does to each (PLAN.md §M46 ▸ Slice 8), and what the sheet
/// shows of the set before it.
@Suite("Metadata batch edits")
struct MetadataBatchEditTests {
    private static func date(_ day: Int, _ hour: Int, offset: Int? = nil) throws -> PhotoDate {
        try #require(
            PhotoDate(
                year: 2023,
                month: 5,
                day: day,
                hour: hour,
                minute: 0,
                second: 0,
                utcOffset: offset
            )
        )
    }

    private static let paris = PhotoLocation(latitude: 48.858370, longitude: 2.294481)

    // MARK: - Photos

    @Test("A photo's own date moves, its zone is set with the clock kept, and nothing else changes")
    func photoDate() throws {
        let original = PhotoMetadata(
            dateTaken: try Self.date(3, 10),
            title: "Kept",
            keywords: ["one"]
        )
        let edit = PhotoBatchEdit(shift: -3600, zone: .set(2 * 3600))
        let edited = try #require(edit.applied(to: original))
        #expect(edited.dateTaken == (try Self.date(3, 9, offset: 2 * 3600)))
        #expect(edited.title == "Kept" && edited.keywords == ["one"])
        #expect(PhotoBatchEdit(zone: .set(nil)).applied(to: PhotoMetadata(
            dateTaken: try Self.date(3, 10, offset: 3600)
        ))?.dateTaken == (try Self.date(3, 10)))
    }

    @Test("A photo with no date keeps none, and still takes the place")
    func undated() throws {
        let edit = PhotoBatchEdit(
            shift: 7200,
            zone: .set(3600),
            place: .set(try #require(Self.paris))
        )
        let edited = try #require(edit.applied(to: PhotoMetadata(title: "No date")))
        #expect(edited.dateTaken == nil)
        #expect(edited.location == Self.paris)
        let removed = PhotoBatchEdit(place: .remove).applied(to: PhotoMetadata(location: Self.paris))
        #expect(removed?.location == nil)
        #expect(
            PhotoBatchEdit(place: .leave).applied(to: PhotoMetadata(location: Self.paris))?.location == Self.paris
        )
    }

    @Test("An empty edit is empty, and a shift out of the calendar gives no photo")
    func emptyAndOutOfRange() throws {
        #expect(PhotoBatchEdit().isEmpty)
        #expect(!PhotoBatchEdit(zone: .set(nil)).isEmpty)
        #expect(!PhotoBatchEdit(place: .remove).isEmpty)
        #expect(!PhotoBatchEdit(place: .remove).changesDate)
        let late = PhotoMetadata(
            dateTaken: PhotoDate(year: 9999, month: 12, day: 31, hour: 23, minute: 0, second: 0)
        )
        #expect(PhotoBatchEdit(shift: 3600).applied(to: late) == nil)
    }

    @Test("The set's first and last dates by the moment, and how many have no date or a place")
    func photoSummary() throws {
        let summary = PhotoBatchSummary([
            PhotoMetadata(dateTaken: try Self.date(4, 12)),
            PhotoMetadata(location: Self.paris),
            // 12:00 at +3 is 09:00 UTC, before 10:00 in no zone.
            PhotoMetadata(dateTaken: try Self.date(4, 12, offset: 3 * 3600), location: Self.paris),
            PhotoMetadata(dateTaken: try Self.date(4, 10)),
            PhotoMetadata()
        ])
        #expect(summary.count == 5)
        #expect(summary.undated == 2)
        #expect(summary.placed == 2)
        #expect(summary.earliest == (try Self.date(4, 12, offset: 3 * 3600)))
        #expect(summary.latest == (try Self.date(4, 12)))
        #expect(PhotoBatchSummary([]).earliest == nil)
    }

    // MARK: - Songs

    private static let song = SoundMetadata(
        title: "Song One", artist: "Old Artist", album: "Old Album", albumArtist: nil,
        trackNumber: 3, trackCount: nil, discNumber: nil, discCount: nil,
        date: "1999", genre: "Rock", composer: "Someone", comment: "Kept"
    )

    @Test("The named fields are set or cleared in every song, and the rest are each song's own")
    func songFields() {
        let edit = SoundBatchEdit(
            fields: [.artist, .album, .albumArtist, .genre, .date],
            values: SoundMetadata(
                artist: "New Artist",
                album: "New Album",
                albumArtist: "New Artist",
                date: "2001"
            )
        )
        let edited = edit.applied(to: Self.song)
        #expect(
            edited.artist == "New Artist" && edited.album == "New Album" && edited.albumArtist == "New Artist"
        )
        #expect(edited.date == "2001")
        #expect(edited.genre == nil, "named with no value: cleared")
        #expect(edited.title == "Song One" && edited.trackNumber == 3 && edited.comment == "Kept")
        #expect(edited.composer == "Someone")
        #expect(SoundBatchEdit().applied(to: Self.song) == Self.song)
    }

    @Test(
        "A count goes only where the song has its number, and a disc number taken away takes its count"
    )
    func songCounts() {
        let counts = SoundBatchEdit(
            fields: [.trackCount, .discCount],
            values: SoundMetadata(trackCount: 12, discCount: 2)
        )
        var unnumbered = Self.song
        unnumbered.trackNumber = nil
        #expect(counts.applied(to: Self.song).trackCount == 12)
        #expect(counts.applied(to: Self.song).discCount == nil, "no disc number to count")
        #expect(counts.applied(to: unnumbered).trackCount == nil)

        let disc = SoundBatchEdit(
            fields: [.discNumber, .discCount],
            values: SoundMetadata(discNumber: 1, discCount: 2)
        )
        let onDisc = disc.applied(to: Self.song)
        #expect(
            onDisc.discNumber == 1 && onDisc.discCount == 2,
            "the number the same edit gives counts"
        )

        var numbered = Self.song
        numbered.discNumber = 2
        numbered.discCount = 2
        let cleared = SoundBatchEdit(fields: [.discNumber]).applied(to: numbered)
        #expect(cleared.discNumber == nil && cleared.discCount == nil)
    }

    @Test(
        "Each field is one value where every song agrees, after trimming, and mixed where they differ"
    )
    func songSummary() {
        var second = Self.song
        second.title = "Song Two"
        second.trackNumber = 4
        second.album = " Old Album\n"
        second.genre = "Pop"
        second.comment = ""
        var third = second
        third.comment = nil
        let summary = SoundBatchSummary([Self.song, second, third])
        #expect(summary.count == 3)
        #expect(summary.value(of: .album) == .same("Old Album"))
        #expect(summary.value(of: .artist) == .same("Old Artist"))
        #expect(summary.value(of: .genre) == .mixed)
        #expect(summary.value(of: .comment) == .mixed)
        #expect(summary.value(of: .albumArtist) == .same(nil))
        #expect(summary.value(of: .trackCount) == .same(nil))
        #expect(
            SoundBatchSummary([second, third]).value(of: .comment) == .same(nil),
            "empty is none"
        )
    }
}
