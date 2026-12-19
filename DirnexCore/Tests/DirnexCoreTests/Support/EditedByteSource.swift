import Foundation

@testable import DirnexCore

/// A file as an edit would leave it, read without writing it: the base file with the edit's patches over
/// it and its new stretch in place of the old (PLAN.md §M46 ▸ Slice 7). What a plan is read back through
/// before anything is written.
struct EditedByteSource: RandomAccessByteSource {
    let base: any RandomAccessByteSource
    let edit: FileSpliceEdit

    var length: UInt64 {
        edit.newLength
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        guard offset < length, count > 0 else { return Data() }
        let end = min(offset + UInt64(count), length)
        let stretchEnd = edit.offset + UInt64(edit.new.count)
        var bytes = Data()
        if offset < edit.offset {
            bytes += try patched(offset..<min(end, edit.offset))
        }
        if offset < stretchEnd, end > edit.offset {
            let lower = max(offset, edit.offset)
            let upper = min(end, stretchEnd)
            let start = edit.new.startIndex + Int(lower - edit.offset)
            bytes += edit.new[start..<start + Int(upper - lower)]
        }
        if end > stretchEnd {
            // Past an equal-length stretch the file is the base again; one that changed the length runs
            // to the end, so nothing is past it.
            bytes += try patched(max(offset, stretchEnd)..<end)
        }
        return bytes
    }

    /// The base's bytes in `range` with the patches over them.
    private func patched(_ range: Range<UInt64>) throws -> Data {
        guard !range.isEmpty else { return Data() }
        // Rebased, since the patches below index it from zero.
        var bytes = try Data(base.read(at: range.lowerBound, count: Int(range.count)))
        for patch in edit.patches {
            let lower = max(patch.offset, range.lowerBound)
            let upper = min(
                patch.offset + UInt64(patch.replacement.count),
                range.lowerBound + UInt64(bytes.count)
            )
            guard lower < upper else { continue }
            let from = patch.replacement.startIndex + Int(lower - patch.offset)
            bytes.replaceSubrange(
                Int(lower - range.lowerBound)..<Int(upper - range.lowerBound),
                with: patch.replacement[from..<from + Int(upper - lower)]
            )
        }
        return bytes
    }
}
