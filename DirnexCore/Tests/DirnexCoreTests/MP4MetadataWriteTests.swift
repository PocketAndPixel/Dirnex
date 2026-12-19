import Foundation
import Testing

@testable import DirnexCore

/// An M4A's tags written into iTunes' items (PLAN.md §M46 ▸ Slice 6), planned in memory and read back by
/// the core's reader, in each place `moov` can stand: last, as FFmpeg writes it; first with a `free` box
/// after it, as `+faststart` does; first with none; and with iTunes' `free` inside `meta`.
@Suite("MP4 metadata write")
struct MP4MetadataWriteTests {
    private typealias Fixture = SoundEditFixture
    private typealias Writer = MP4TestWriter

    @Test(
        "moov last: written again at the end with the file's new length, the sound and its offsets unmoved"
    )
    func moovLast() throws {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        let (saved, plan) = try Fixture.saved(
            Fixture.retitled(data, "A Much Longer Title Than Before"),
            data
        )
        let moov = try Fixture.box(["moov"], in: data)
        #expect(plan.edit.tailStart == UInt64(moov.start))
        #expect(
            saved.count == data.count + "A Much Longer Title Than Before".utf8.count - "Track Three".utf8.count
        )
        #expect(saved.prefix(moov.start) == data.prefix(moov.start))
        #expect(try Fixture.chunkOffsets(saved) == Fixture.chunkOffsets(data))
        #expect(try Fixture.items(saved) == Fixture.items(data), "the title in its place")
        #expect(try Fixture.tags(saved).title == "A Much Longer Title Than Before")
    }

    @Test("moov first, with FFmpeg's free box after it: a shorter edit leaves the free box larger")
    func freeAfter() throws {
        let data = try Fixture.bytes("lavf-faststart.m4a")
        let (saved, plan) = try Fixture.saved(Fixture.retitled(data, "Track 3"), data)
        #expect(plan.edit.keepsLength)
        #expect(saved.count == data.count)
        #expect(
            try Fixture.box(["free"], in: saved).end - Fixture.box(["free"], in: saved).start == 8 + 4
        )
        #expect(try Fixture.chunkOffsets(saved) == Fixture.chunkOffsets(data))
        #expect(try Fixture.sound(saved) == Fixture.sound(data))
    }

    @Test("moov first: an edit eight bytes longer takes the free box whole")
    func freeTaken() throws {
        let data = try Fixture.bytes("lavf-faststart.m4a")
        let title = "Track Three, Second"
        #expect(title.utf8.count - "Track Three".utf8.count == 8)
        let (saved, plan) = try Fixture.saved(Fixture.retitled(data, title), data)
        #expect(plan.edit.keepsLength)
        #expect(saved.count == data.count)
        #expect(Fixture.boxes(saved, 0..<saved.count).map(\.type) == ["ftyp", "moov", "mdat"])
        #expect(try Fixture.chunkOffsets(saved) == Fixture.chunkOffsets(data))
    }

    @Test(
        "moov first with no room: the sound moves by the difference and 4 KiB, and every chunk offset with it"
    )
    func shifted() throws {
        let data = try Fixture.bytes("lavf-faststart.m4a")
        let title = "Track Three," + String(repeating: " longer", count: 10)
        let (saved, plan) = try Fixture.saved(Fixture.retitled(data, title), data)
        #expect(!plan.edit.keepsLength)
        let growth = title.utf8.count - "Track Three".utf8.count
        #expect(
            Fixture.boxes(saved, 0..<saved.count).map(\.type) == [
                "ftyp",
                "moov",
                "free",
                "free",
                "mdat"
            ]
        )
        #expect(
            try Fixture.box(["free"], in: saved).end - Fixture.box(["free"], in: saved).start == 4096
        )
        #expect(
            try Fixture.chunkOffsets(saved) == Fixture.chunkOffsets(data).map { $0 + growth + 4096 }
        )
        #expect(try Fixture.sound(saved) == Fixture.sound(data))
        #expect(saved.count == data.count + growth + 4096)
    }

    @Test(
        "moov straight before the sound: a shorter edit leaves a free box, a slightly shorter one moves the sound"
    )
    func noFree() throws {
        // The fixture without its free box, the sound eight bytes earlier.
        let fast = try Fixture.bytes("lavf-faststart.m4a")
        let free = try Fixture.box(["free"], in: fast)
        var moov = MP4Edit(
            bytes: [UInt8](fast[try Fixture.box(["moov"], in: fast).start..<free.start])
        )
        try moov.shiftChunkOffsets(from: UInt64(free.start), by: -8)
        let data = fast.prefix(try Fixture.box(["moov"], in: fast).start) + Data(moov.bytes) + fast[
            free.end...
        ]
        #expect(try Fixture.tags(data).title == "Track Three")

        let shorter = try Fixture.saved(Fixture.retitled(data, "Tr"), data)
        #expect(shorter.plan.edit.keepsLength)
        #expect(
            Fixture.boxes(shorter.data, 0..<shorter.data.count).map(\.type) == [
                "ftyp",
                "moov",
                "free",
                "mdat"
            ]
        )
        #expect(try Fixture.chunkOffsets(shorter.data) == Fixture.chunkOffsets(data))

        let little = try Fixture.saved(Fixture.retitled(data, "Track Thr"), data)
        #expect(!little.plan.edit.keepsLength, "two bytes cannot be a free box")
        #expect(
            try Fixture.chunkOffsets(little.data) == Fixture.chunkOffsets(data).map { $0 - 2 + 4096 }
        )
        #expect(try Fixture.sound(little.data) == Fixture.sound(data))
    }

    @Test("iTunes' free box after ilst takes the edit inside meta, and nothing else moves")
    func freeInsideMeta() throws {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        let list = try Fixture.box(["moov", "udta", "meta", "ilst"], in: data)
        let growing = try [["moov"], ["moov", "udta"], ["moov", "udta", "meta"]].map { try Fixture.box(
            $0,
            in: data
        ) }
        let roomy = Fixture.inserting(
            Writer.box("free", [UInt8](repeating: 0, count: 56)),
            into: data,
            at: list.end,
            growing: growing
        )
        #expect(try Fixture.tags(roomy).title == "Track Three")

        let (saved, plan) = try Fixture.saved(Fixture.retitled(roomy, "Track Three, Again"), roomy)
        #expect(plan.edit.keepsLength)
        let meta = try Fixture.box(["moov", "udta", "meta"], in: saved)
        let inner = Fixture.boxes(saved, meta.start + 12..<meta.end)
        #expect(inner.map(\.type) == ["hdlr", "ilst", "free"])
        #expect(inner[2].end - inner[2].start == 64 - 7)
    }
}
