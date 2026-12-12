import Foundation

/// Where a text track's samples are in an MP4 and when each shows (PLAN.md §M45 ▸ Slice 7): its time
/// table, its chunks and its sizes, put together.
///
/// Every line's time is known before one is read, so the player reads a line when its time comes and a
/// seek reads only the lines at its target.
struct MP4SampleTable: Equatable, Sendable {
    struct Sample: Equatable, Sendable {
        /// When it shows and when it goes, in nanoseconds of the film's clock.
        let start: Int64
        let end: Int64
        let offset: UInt64
        let size: Int
    }

    /// In the order they show.
    let samples: [Sample]

    static let empty = MP4SampleTable(samples: [])

    /// The most samples read. A drone's telemetry track has one for each picture, 108 000 an hour.
    private static let sampleLimit = 2_000_000

    private init(samples: [Sample]) {
        self.samples = samples
    }

    /// The table in `range`, a track's `stbl`, its times moved as its `edits` say. Empty for a track
    /// whose tables do not agree, or one with no time scale.
    init(
        in range: Range<UInt64>,
        mediaHeader: Data,
        edits: Data?,
        movieTimescale: UInt32,
        with reader: inout MP4BoxReader
    ) throws {
        let isLong = MP4Bytes.uint8(mediaHeader, at: 0) == 1
        let timescale = Int64(MP4Bytes.uint32(mediaHeader, at: isLong ? 20 : 12))
        guard timescale > 0,
              let times = try reader.body(["stts"], in: range),
              let sizes = try reader.body(["stsz"], in: range),
              let chunkRuns = try reader.body(["stsc"], in: range)
        else {
            samples = []
            return
        }
        let chunks: [UInt64]
        if let short = try reader.body(["stco"], in: range) {
            chunks = Self.entries(short, from: 4, width: 4).map { UInt64(
                MP4Bytes.uint32(short, at: $0)
            ) }
        } else if let long = try reader.body(["co64"], in: range) {
            chunks = Self.entries(long, from: 4, width: 8).map { MP4Bytes.uint64(long, at: $0) }
        } else {
            chunks = []
        }
        let placed = Self.places(sizes: Self.sizes(sizes), chunkRuns: chunkRuns, chunks: chunks)
        let shift = Self.shift(edits, timescale: timescale, movieTimescale: Int64(movieTimescale))
        var samples: [Sample] = []
        samples.reserveCapacity(placed.count)
        var tick: Int64 = 0
        for entry in Self.entries(times, from: 4, width: 8) {
            let count = Int(MP4Bytes.uint32(times, at: entry))
            let duration = Int64(MP4Bytes.uint32(times, at: entry + 4))
            for _ in 0..<min(count, placed.count - samples.count) {
                let place = placed[samples.count]
                samples.append(Sample(
                    start: Self.nanoseconds(tick, timescale) &+ shift,
                    end: Self.nanoseconds(tick + duration, timescale) &+ shift,
                    offset: place.offset,
                    size: place.size
                ))
                tick += duration
            }
        }
        self.samples = samples
    }

    /// The samples showing at some time from `start` up to `end`, by their place in the table.
    func indices(showingFrom start: Int64, to end: Int64) -> Range<Int> {
        let first = firstIndex { $0.end > start }
        return first..<max(first, firstIndex { $0.start >= end })
    }

    /// The first index `isPast` holds for, which it does for every one after it.
    private func firstIndex(where isPast: (Sample) -> Bool) -> Int {
        var low = 0
        var high = samples.count
        while low < high {
            let middle = (low + high) / 2
            if isPast(samples[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    // MARK: - The tables

    /// Where each entry of `table` starts, its count at `from` and `width` bytes an entry, no more than
    /// the table holds.
    private static func entries(_ table: Data, from count: Int, width: Int) -> StrideTo<Int> {
        let stated = Int(MP4Bytes.uint32(table, at: count))
        let held = max(0, (table.count - count - 4) / width)
        return stride(from: count + 4, to: count + 4 + min(stated, held) * width, by: width)
    }

    /// Each sample's size: one for them all, or a list.
    private static func sizes(_ table: Data) -> [Int] {
        let size = Int(MP4Bytes.uint32(table, at: 4))
        if size > 0 {
            return Array(
                repeating: size,
                count: min(Int(MP4Bytes.uint32(table, at: 8)), sampleLimit)
            )
        }
        return entries(table, from: 8, width: 4).prefix(sampleLimit).map { Int(
            MP4Bytes.uint32(table, at: $0)
        ) }
    }

    /// Each sample's place in the file. `chunkRuns` says how many samples each chunk holds, a run of
    /// chunks at a time, numbered from 1; the samples of a chunk follow one another.
    private static func places(
        sizes: [Int],
        chunkRuns: Data,
        chunks: [UInt64]
    ) -> [(offset: UInt64, size: Int)] {
        let runs = entries(chunkRuns, from: 4, width: 12).map {
            (
                first: Int(MP4Bytes.uint32(chunkRuns, at: $0)),
                count: Int(MP4Bytes.uint32(chunkRuns, at: $0 + 4))
            )
        }
        var placed: [(offset: UInt64, size: Int)] = []
        placed.reserveCapacity(sizes.count)
        for (index, run) in runs.enumerated() {
            let next = index + 1 < runs.count ? runs[index + 1].first : chunks.count + 1
            guard run.first >= 1, run.first < next, next <= chunks.count + 1 else { continue }
            for chunk in run.first..<next {
                var offset = chunks[chunk - 1]
                for _ in 0..<min(run.count, sizes.count - placed.count) {
                    let size = sizes[placed.count]
                    placed.append((offset, size))
                    offset = offset &+ UInt64(size)
                }
            }
        }
        return placed
    }

    // MARK: - Time

    /// `ticks` of `timescale` a second, or the latest time there is for one a broken table puts past it.
    private static func nanoseconds(_ ticks: Int64, _ timescale: Int64) -> Int64 {
        let whole = (ticks / timescale).multipliedReportingOverflow(by: 1_000_000_000)
        guard !whole.overflow else { return .max }
        let sum = whole.partialValue.addingReportingOverflow(
            ticks % timescale * 1_000_000_000 / timescale
        )
        return sum.overflow ? .max : sum.partialValue
    }

    /// What a track's edit list adds to its times, in nanoseconds: the empty edits it opens with, less
    /// where in the track its first real edit starts. A list that goes on to cut the track up is read
    /// no further, since AVFoundation plays those and no file here has one.
    private static func shift(_ edits: Data?, timescale: Int64, movieTimescale: Int64) -> Int64 {
        guard let edits else { return 0 }
        let isLong = MP4Bytes.uint8(edits, at: 0) == 1
        var empty: Int64 = 0
        for entry in entries(edits, from: 4, width: isLong ? 20 : 12) {
            let duration = isLong ? Int64(clamping: MP4Bytes.uint64(edits, at: entry))
                : Int64(MP4Bytes.uint32(edits, at: entry))
            let start = isLong ? Int64(bitPattern: MP4Bytes.uint64(edits, at: entry + 8))
                : Int64(Int32(bitPattern: MP4Bytes.uint32(edits, at: entry + 4)))
            if start >= 0 { return empty &- nanoseconds(start, timescale) }
            if movieTimescale > 0 { empty = empty &+ nanoseconds(duration, movieTimescale) }
        }
        return empty
    }
}
