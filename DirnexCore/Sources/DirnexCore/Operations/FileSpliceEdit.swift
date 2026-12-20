import Foundation

/// An edit written into a file in place (PLAN.md §M46 ▸ Slice 7): patches small enough for the undo
/// journal, and at most one stretch of the file written again, which may change the file's length only
/// where it runs to the end.
///
/// A film's header edited where it lies is patches, or a stretch where the change moved megabytes of it.
/// One written again where `moov` is last is a stretch to the file's new end. One moved to the end of the
/// file, where `moov` comes first with no room beside it, is both: the old header's type patched to
/// `free`, and the new header written after everything else. Nothing outside the patches and the stretch
/// moves, so a film of any size costs a few megabytes.
struct FileSpliceEdit: Equatable, Sendable {
    /// Each outside the stretch.
    let patches: [FilePatch]
    /// Where the stretch starts.
    let offset: UInt64
    /// What the file holds in the stretch.
    let old: Data
    /// What it holds there once written; as long as ``old`` unless the stretch runs to the end.
    let new: Data
    /// The file's length when planned.
    let fileLength: UInt64

    init(
        patches: [FilePatch],
        offset: UInt64 = 0,
        old: Data = Data(),
        new: Data = Data(),
        fileLength: UInt64
    ) {
        precondition(old.count == new.count || offset + UInt64(old.count) == fileLength)
        self.patches = patches
        self.offset = offset
        self.old = old
        self.new = new
        self.fileLength = fileLength
    }

    /// The file's length once written.
    var newLength: UInt64 {
        fileLength - UInt64(old.count) + UInt64(new.count)
    }

    var hasStretch: Bool {
        old != new
    }

    var isEmpty: Bool {
        patches.isEmpty && !hasStretch
    }

    /// The edit that puts the old bytes back.
    var inverse: FileSpliceEdit {
        FileSpliceEdit(
            patches: patches.inverse,
            offset: offset,
            old: new,
            new: old,
            fileLength: newLength
        )
    }
}

/// Writing a ``FileSpliceEdit`` into the file it was planned for, in place, so the inode and everything
/// on it stay (`InPlaceFileWrite`).
enum FileSpliceWrite {
    /// Writes the edit, then gives the file the modification time `modified` when one is given.
    ///
    /// **A stretch that grows the file is written before the patches**, and any other after them. A header
    /// moved to the end is appended first and the old one marked `free` second, so between the two the
    /// file holds both, and reads as it did, rather than neither. Undone, the old header gets its type
    /// back before the new one is cut off, for the same reason.
    ///
    /// A write that fails partway puts back the old stretch, the old length, every patch's original and
    /// the old modification time before it throws, so the file is left as it was unless that fails too.
    static func apply(
        _ edit: FileSpliceEdit,
        toFileAt path: String,
        modified: timespec? = nil,
        writer: FilePatchWrite.Writer = FilePatchWrite.writeAll
    ) throws(InPlaceWriteFailure) {
        let descriptor = open(path, O_WRONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw .opening(errno) }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw .opening(errno) }
        guard UInt64(status.st_size) == edit.fileLength else { throw .opening(EIO) }
        func putBack() {
            if edit.hasStretch {
                _ = FilePatchWrite.writeAll(descriptor, edit.old, edit.offset)
                ftruncate(descriptor, off_t(edit.fileLength))
            }
            for patch in edit.patches.reversed() {
                _ = FilePatchWrite.writeAll(descriptor, patch.original, patch.offset)
            }
            fsync(descriptor)
            var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), status.st_mtimespec]
            futimens(descriptor, &times)
        }
        func writeStretch() -> Int32 {
            guard edit.hasStretch else { return 0 }
            let code = writer(descriptor, edit.new, edit.offset)
            guard code == 0 else { return code }
            guard edit.newLength != edit.fileLength else { return 0 }
            return ftruncate(descriptor, off_t(edit.newLength)) == 0 ? 0 : errno
        }
        func writePatches() -> Int32 {
            for patch in edit.patches {
                let code = writer(descriptor, patch.replacement, patch.offset)
                guard code == 0 else { return code }
            }
            return 0
        }
        let stretchFirst = edit.new.count > edit.old.count
        for writesStretch in [stretchFirst, !stretchFirst] {
            let code = writesStretch ? writeStretch() : writePatches()
            guard code == 0 else {
                putBack()
                throw .writing(code)
            }
            // Each half reaches the disk before the next starts, so the order above holds after a crash.
            fsync(descriptor)
        }
        guard fsync(descriptor) == 0 else { throw .writing(errno) }
        guard let modified else { return }
        var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), modified]
        guard futimens(descriptor, &times) == 0 else { throw .writing(errno) }
    }

    /// Whether `source`, the file once written, has the edit's length, each patch's replacement where it
    /// goes, and the new stretch where it goes.
    static func holds(_ edit: FileSpliceEdit, source: any RandomAccessByteSource) -> Bool {
        guard source.length == edit.newLength else { return false }
        for patch in edit.patches {
            guard (try? source.read(at: patch.offset, count: patch.replacement.count)) == patch.replacement
            else { return false }
        }
        return edit.new.isEmpty || (try? source.read(at: edit.offset, count: edit.new.count)) == edit.new
    }

    /// Whether the file at `path` holds what the edit expects to replace: its length, each patch's
    /// original, and the old stretch.
    static func holdsOriginals(of edit: FileSpliceEdit, fileAt path: String) -> Bool {
        guard let source = try? FileByteSource(url: URL(fileURLWithPath: path)) else { return false }
        return holds(edit.inverse, source: source)
    }
}
