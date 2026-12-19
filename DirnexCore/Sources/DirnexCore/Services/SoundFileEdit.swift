import Foundation

/// What saving an edit of a song's tags writes (PLAN.md §M46 ▸ Slice 6): stretches of the file replaced,
/// each with the bytes it held, sorted and apart.
///
/// **Where every stretch keeps its length, the edit is patches**, which change only the bytes that differ:
/// a FLAC file's comments taken from its padding, an ID3 tag's frames from its own, an MP4's items from a
/// `free` box beside them. **Where one does not, the file from the first stretch on is written again**,
/// its later bytes moved: a tag that outgrew its room, or an MP3 that had none.
struct SoundFileEdit: Equatable, Sendable {
    struct Replacement: Equatable, Sendable {
        let offset: UInt64
        let original: Data
        let replacement: Data

        var range: Range<UInt64> {
            offset..<offset + UInt64(original.count)
        }
    }

    /// Sorted, and apart from one another.
    let replacements: [Replacement]
    /// The file's length when planned.
    let fileLength: UInt64

    init(_ replacements: [Replacement], fileLength: UInt64) {
        self.replacements = replacements.filter { $0.original != $0.replacement }.sorted { $0.offset < $1.offset }
        self.fileLength = fileLength
    }

    /// Whether the edit changes nothing.
    var isEmpty: Bool {
        replacements.isEmpty
    }

    /// Whether every stretch keeps its length, so the edit is ``patches``.
    var keepsLength: Bool {
        replacements.allSatisfy { $0.original.count == $0.replacement.count }
    }

    /// The patches, for an edit that keeps the length.
    var patches: [FilePatch] {
        replacements.flatMap { FilePatch.differences(
            between: [UInt8]($0.original),
            and: [UInt8]($0.replacement),
            at: $0.offset
        ) }
    }

    /// The file's length once written.
    var newLength: UInt64 {
        replacements.reduce(fileLength) { $0 - UInt64($1.original.count) + UInt64(
            $1.replacement.count
        ) }
    }

    /// Where a written tail starts: the first stretch.
    var tailStart: UInt64 {
        replacements.first?.offset ?? fileLength
    }

    /// The file from ``tailStart`` on, as pieces: new bytes, or a stretch of the old file. A stretch is
    /// counted from ``tailStart``.
    enum Piece: Equatable, Sendable {
        case bytes(Data)
        case original(Range<Int>)
    }

    var tail: [Piece] {
        let start = tailStart
        var pieces: [Piece] = []
        var cursor = start
        for replacement in replacements {
            if replacement.offset > cursor {
                pieces.append(.original(Int(cursor - start)..<Int(replacement.offset - start)))
            }
            pieces.append(.bytes(replacement.replacement))
            cursor = replacement.range.upperBound
        }
        if cursor < fileLength { pieces.append(
            .original(Int(cursor - start)..<Int(fileLength - start))
        ) }
        return pieces
    }

    /// The most bytes a tail holds, old and new, past which the edit is refused rather than written:
    /// the tail is read whole and kept to put back.
    static let tailLimit: UInt64 = 1 << 30

    /// Where the bytes at `offset` of the old file are once written: moved by every stretch before them
    /// that changed its length. `nil` for bytes inside a stretch.
    func newOffset(of offset: UInt64) -> UInt64? {
        var shift: Int64 = 0
        for replacement in replacements {
            if offset < replacement.offset { break }
            if replacement.range.contains(offset) { return nil }
            shift += Int64(replacement.replacement.count) - Int64(replacement.original.count)
        }
        return UInt64(Int64(offset) + shift)
    }
}

/// Writing a ``SoundFileEdit`` into the file it was planned for, in place, so the inode and everything on
/// it stay (`InPlaceFileWrite`).
enum SoundFileWrite {
    /// Writes `data` at `offset` in the open file `descriptor`, and answers 0 or an `errno`. The seam a
    /// test replaces to fail a write partway.
    typealias Writer = FilePatchWrite.Writer

    /// The old file's bytes from the edit's first stretch on, which a tail write needs to write the moved
    /// ones from and to put back; `nil` when they cannot all be read.
    static func readTail(of edit: SoundFileEdit, fileAt path: String) -> Data? {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0, UInt64(status.st_size) == edit.fileLength else { return nil }
        return read(descriptor, from: edit.tailStart, count: Int(edit.fileLength - edit.tailStart))
    }

    /// Writes an edit that changes the length: the new tail is written over `old`, the old one as
    /// ``readTail(of:fileAt:)`` read it, piece by piece, and the file is cut or grown to its new length. A
    /// write that fails partway writes the old tail back with the old length and modification time before
    /// it throws.
    static func writeTail(
        _ edit: SoundFileEdit,
        old: Data,
        toFileAt path: String,
        writer: Writer = FilePatchWrite.writeAll
    ) throws(InPlaceWriteFailure) {
        let descriptor = open(path, O_WRONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw .opening(errno) }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw .opening(errno) }
        let start = edit.tailStart
        guard UInt64(status.st_size) == edit.fileLength, UInt64(old.count) == edit.fileLength - start else {
            throw .opening(EIO)
        }
        func putBack() {
            _ = FilePatchWrite.writeAll(descriptor, old, start)
            ftruncate(descriptor, off_t(edit.fileLength))
            fsync(descriptor)
            var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), status.st_mtimespec]
            futimens(descriptor, &times)
        }
        var position = start
        for piece in edit.tail {
            let data = switch piece {
            case let .bytes(bytes): bytes
            case let .original(range): old[
                    old.startIndex + range.lowerBound..<old.startIndex + range.upperBound
                ]
            }
            let code = writer(descriptor, Data(data), position)
            guard code == 0 else {
                putBack()
                throw .writing(code)
            }
            position += UInt64(data.count)
        }
        guard ftruncate(descriptor, off_t(edit.newLength)) == 0 else {
            let code = errno
            putBack()
            throw .writing(code)
        }
        guard fsync(descriptor) == 0 else { throw .writing(errno) }
    }

    /// Puts back what a tail write replaced: `old` from the edit's first stretch on, the old length, and
    /// the modification time `modified`. `true` when that worked.
    @discardableResult
    static func restoreTail(
        _ edit: SoundFileEdit,
        old: Data,
        toFileAt path: String,
        modified: timespec?
    ) -> Bool {
        let descriptor = open(path, O_WRONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard FilePatchWrite.writeAll(descriptor, old, edit.tailStart) == 0,
              ftruncate(descriptor, off_t(edit.fileLength)) == 0, fsync(descriptor) == 0
        else { return false }
        guard let modified else { return true }
        var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), modified]
        return futimens(descriptor, &times) == 0
    }

    /// Whether `source`, the file once written, holds each stretch's new bytes where the edit put them,
    /// and has the length it gave the file.
    static func holds(_ edit: SoundFileEdit, source: any RandomAccessByteSource) -> Bool {
        guard source.length == edit.newLength else { return false }
        var shift: Int64 = 0
        for replacement in edit.replacements {
            let at = UInt64(Int64(replacement.offset) + shift)
            guard (try? source.read(at: at, count: replacement.replacement.count)) == replacement.replacement
            else { return false }
            shift += Int64(replacement.replacement.count) - Int64(replacement.original.count)
        }
        return true
    }

    /// Whether the bytes a tail write moved are where it put them, compared in pieces of a mebibyte with
    /// `old`, the old file's tail as ``readTail(of:fileAt:)`` read it. `new` reads the file as written.
    static func movedIntact(_ edit: SoundFileEdit, old tail: Data, new: any RandomAccessByteSource) -> Bool {
        let old = TailByteSource(tail: tail, start: edit.tailStart)
        var cursor: UInt64 = edit.tailStart
        var stretches: [Range<UInt64>] = []
        for replacement in edit.replacements {
            if replacement.offset > cursor { stretches.append(cursor..<replacement.offset) }
            cursor = replacement.range.upperBound
        }
        if cursor < edit.fileLength { stretches.append(cursor..<edit.fileLength) }
        let piece: UInt64 = 1 << 20
        for stretch in stretches {
            guard let target = edit.newOffset(of: stretch.lowerBound) else { return false }
            var offset = stretch.lowerBound
            while offset < stretch.upperBound {
                let count = Int(min(piece, stretch.upperBound - offset))
                guard let before = try? old.read(at: offset, count: count),
                      let after = try? new.read(
                          at: target + (offset - stretch.lowerBound),
                          count: count
                      ),
                      before.count == count, before == after
                else { return false }
                offset += UInt64(count)
            }
        }
        return true
    }

    /// A file's tail held in memory, read at the offsets it had in the file.
    private struct TailByteSource: RandomAccessByteSource {
        let tail: Data
        let start: UInt64

        var length: UInt64 {
            start + UInt64(tail.count)
        }

        func read(at offset: UInt64, count: Int) throws -> Data {
            guard offset >= start, offset < length else { return Data() }
            let from = tail.startIndex + Int(offset - start)
            return tail[from..<min(from + count, tail.endIndex)]
        }
    }

    /// `count` bytes from `offset` of the open file, or `nil` short of them.
    private static func read(_ descriptor: Int32, from offset: UInt64, count: Int) -> Data? {
        var data = Data(count: count)
        let done = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress else { return count == 0 }
            var read = 0
            while read < count {
                let got = pread(descriptor, base + read, count - read, off_t(offset) + off_t(read))
                if got < 0, errno == EINTR { continue }
                guard got > 0 else { return false }
                read += got
            }
            return true
        }
        return done ? data : nil
    }
}
