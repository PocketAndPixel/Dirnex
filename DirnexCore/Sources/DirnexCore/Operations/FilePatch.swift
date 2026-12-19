import Foundation

/// Bytes to write over others in a file, with the bytes they replace (PLAN.md §M46 ▸ Slice 4).
///
/// An edit of a film's metadata changes a few kilobytes of its head and nothing else, so it is written
/// as patches rather than as the whole file, and kept in the undo journal the same way: the patches
/// that put the old bytes back, which are the edit's own with the two sides swapped.
public struct FilePatch: Sendable, Equatable, Codable {
    public let offset: UInt64
    /// What the file holds there before the patch is written.
    public let original: Data
    /// What the patch writes, as long as `original`.
    public let replacement: Data

    public init(offset: UInt64, original: Data, replacement: Data) {
        self.offset = offset
        self.original = original
        self.replacement = replacement
    }

    /// The patch that undoes this one.
    public var inverse: FilePatch {
        FilePatch(offset: offset, original: replacement, replacement: original)
    }

    /// The patches that turn `old` into `new`, two arrays of one length laid at `offset` in a file: one
    /// for each stretch where they differ, joined across a gap shorter than `joining` bytes, since a
    /// patch of its own costs more than the bytes it would skip.
    static func differences(
        between old: [UInt8],
        and new: [UInt8],
        at offset: UInt64,
        joining: Int = 32
    ) -> [FilePatch] {
        precondition(old.count == new.count)
        var spans: [Range<Int>] = []
        var index = 0
        while index < old.count {
            guard old[index] != new[index] else {
                index += 1
                continue
            }
            var end = index + 1
            while end < old.count, old[end] != new[end] {
                end += 1
            }
            if let last = spans.last, index - last.upperBound < joining {
                spans[spans.count - 1] = last.lowerBound..<end
            } else {
                spans.append(index..<end)
            }
            index = end
        }
        return spans.map { span in
            FilePatch(
                offset: offset + UInt64(span.lowerBound),
                original: Data(old[span]),
                replacement: Data(new[span])
            )
        }
    }
}

public extension [FilePatch] {
    /// The patches that undo these, in the order that does it.
    var inverse: [FilePatch] {
        reversed().map(\.inverse)
    }

    /// How many bytes they write.
    var byteCount: Int {
        reduce(0) { $0 + $1.replacement.count }
    }
}

/// A file's size and modification time to the nanosecond: what an edit in place checks the file
/// against before it writes, and the time an undo gives the file back.
///
/// ``ArchiveUndoWitness`` keeps the time as a `Date`, which sits up to 179 ns from the stamp, and so can
/// say whether a file is unchanged but cannot set the stamp back. An undo that writes in place has to,
/// or the redo after it would find the file changed.
public struct FileStamp: Sendable, Equatable, Codable {
    public let byteSize: Int64
    public let seconds: Int64
    public let nanoseconds: Int64

    public init(byteSize: Int64, seconds: Int64, nanoseconds: Int64) {
        self.byteSize = byteSize
        self.seconds = seconds
        self.nanoseconds = nanoseconds
    }

    /// The stamp of the file at `path`, following a symlink; `nil` when there is no file to read.
    public static func current(ofFileAt path: String) -> FileStamp? {
        var status = stat()
        guard stat(path, &status) == 0 else { return nil }
        return FileStamp(
            byteSize: Int64(status.st_size),
            seconds: Int64(status.st_mtimespec.tv_sec),
            nanoseconds: Int64(status.st_mtimespec.tv_nsec)
        )
    }

    /// Whether the file at `path` has this size and a modification time within two microseconds of
    /// this one.
    ///
    /// The two microseconds are for Get Info's undo of a Save that set the Modified date too. It puts
    /// back the date the film write left before the film write's own undo runs, and puts it back
    /// through a `Date`, up to 179 ns off, by `utimes`, which keeps whole microseconds (measured
    /// 2026-12-16: 4 ns apart on one run, and the truncation alone can cost 999). A write by anyone
    /// else moves the time by far more.
    public func matchesFile(at path: String) -> Bool {
        guard let current = Self.current(ofFileAt: path), current.byteSize == byteSize else { return false }
        let apart = (current.seconds - seconds) * 1_000_000_000 + current.nanoseconds - nanoseconds
        return abs(apart) < 2000
    }

    var modification: timespec {
        timespec(tv_sec: Int(seconds), tv_nsec: Int(nanoseconds))
    }

    /// The same stamp as a witness, for a caller that compares by `ArchiveUndoWitness`.
    public var witness: ArchiveUndoWitness {
        ArchiveUndoWitness(
            byteSize: byteSize,
            modified: Date(timeIntervalSince1970: TimeInterval(seconds))
                .addingTimeInterval(TimeInterval(nanoseconds) / 1_000_000_000)
        )
    }
}

/// Writing patches into a file in place (PLAN.md §M46 ▸ Slice 4), which keeps the file and everything on
/// it, as `InPlaceFileWrite` does for a whole file.
enum FilePatchWrite {
    /// Writes `data` at `offset` in the open file `descriptor`, and answers 0 or an `errno`. The seam a
    /// test replaces to fail a write partway.
    typealias Writer = @Sendable (_ descriptor: Int32, _ data: Data, _ offset: UInt64) -> Int32

    /// Writes each patch's replacement, then gives the file the modification time `modified` when one is
    /// given. A write that fails partway puts back every patch's original before it throws, so the file
    /// is left as it was unless that fails too.
    static func apply(
        _ patches: [FilePatch],
        toFileAt path: String,
        modified: timespec? = nil,
        writer: Writer = writeAll
    ) throws(InPlaceWriteFailure) {
        let descriptor = open(path, O_WRONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw .opening(errno) }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw .opening(errno) }
        for (index, patch) in patches.enumerated() {
            let code = writer(descriptor, patch.replacement, patch.offset)
            guard code == 0 else {
                // The old bytes back, and the old time with them, so the file matches what was read.
                for written in patches[...index].reversed() {
                    _ = writeAll(descriptor, written.original, written.offset)
                }
                fsync(descriptor)
                var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), status.st_mtimespec]
                futimens(descriptor, &times)
                throw .writing(code)
            }
        }
        guard fsync(descriptor) == 0 else { throw .writing(errno) }
        guard let modified else { return }
        var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), modified]
        guard futimens(descriptor, &times) == 0 else { throw .writing(errno) }
    }

    /// Whether the file at `path` holds each patch's original where the patch would write.
    static func holdsOriginals(of patches: [FilePatch], fileAt path: String) -> Bool {
        guard let source = try? FileByteSource(url: URL(fileURLWithPath: path)) else { return false }
        return patches.allSatisfy { patch in
            (try? source.read(at: patch.offset, count: patch.original.count)) == patch.original
        }
    }

    /// The ordinary writer: every byte, through as many `pwrite(2)` calls as it takes.
    static let writeAll: Writer = { descriptor, data, offset in
        data.withUnsafeBytes { buffer -> Int32 in
            guard var next = buffer.baseAddress else { return 0 }
            var left = buffer.count
            var position = off_t(offset)
            while left > 0 {
                let count = pwrite(descriptor, next, left, position)
                if count < 0 {
                    if errno == EINTR { continue }
                    return errno
                }
                next += count
                left -= count
                position += off_t(count)
            }
            return 0
        }
    }
}
