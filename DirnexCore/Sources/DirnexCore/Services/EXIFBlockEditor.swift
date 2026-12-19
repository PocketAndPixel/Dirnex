/// Changes to an ``EXIFBlock`` that leave every byte nothing changed where it was (PLAN.md §M46 ▸
/// Slice 5).
///
/// A directory that changes is written again, in its old place when it is no larger and after the end
/// of the block when it is, and the parent's pointer to it follows. A value that changes goes where the
/// old one was when it fits and after the end when it does not. Entries the edit does not name keep
/// their four bytes as stored, so their values, a maker note among them, are found where they always
/// were. The bytes the edit leaves unreferenced, an old date, an old directory, a removed place, are
/// set to zero, except where anything still kept points into them.
struct EXIFBlockEditor {
    /// A value the edit gives an entry.
    struct Value: Equatable, Sendable {
        let type: UInt16
        let count: UInt32
        let bytes: [UInt8]

        /// ASCII, as UTF-8 with its NUL: ImageIO writes and reads UTF-8 there (probed 2026-12-16).
        static func text(_ text: String) -> Value {
            let bytes = Array(text.utf8) + [0]
            return Value(type: 2, count: UInt32(bytes.count), bytes: bytes)
        }

        static func bytes(_ bytes: [UInt8]) -> Value {
            Value(type: 1, count: UInt32(bytes.count), bytes: bytes)
        }

        static func undefined(_ bytes: [UInt8]) -> Value {
            Value(type: 7, count: UInt32(bytes.count), bytes: bytes)
        }

        static func short(_ value: UInt16, _ order: EXIFBlock.ByteOrder) -> Value {
            Value(type: 3, count: 1, bytes: EXIFBlock.bytes(of: value, order))
        }

        /// RATIONALs, each a numerator and a denominator.
        static func rationals(_ parts: [(UInt32, UInt32)], _ order: EXIFBlock.ByteOrder) -> Value {
            let bytes = parts.flatMap { EXIFBlock.bytes(of: $0.0, order) + EXIFBlock.bytes(
                of: $0.1,
                order
            ) }
            return Value(type: 5, count: UInt32(parts.count), bytes: bytes)
        }
    }

    enum Failure: Error, Equatable {
        /// The directory the edit names is not one an edit may create or replace.
        case unsupportedDirectory
    }

    let original: EXIFBlock
    var order: EXIFBlock.ByteOrder {
        original.order
    }

    /// Per directory, the tags the edit sets, `nil` for one it removes.
    private var changes: [EXIFBlock.DirectoryKind: [UInt16: Value?]] = [:]
    /// Directories written whole from these entries, the old ones' bytes cleared.
    private var replaced: [EXIFBlock.DirectoryKind: [UInt16: Value]] = [:]
    private var removed: Set<EXIFBlock.DirectoryKind> = []

    init(_ block: EXIFBlock) {
        original = block
    }

    /// A block with nothing in it but an empty IFD0, for a file that has no EXIF.
    static func empty(order: EXIFBlock.ByteOrder = .bigEndian) -> EXIFBlockEditor {
        let mark: [UInt8] = order == .bigEndian ? [0x4D, 0x4D] : [0x49, 0x49]
        let bytes = mark + EXIFBlock.bytes(of: UInt16(42), order) + EXIFBlock.bytes(
            of: UInt32(8),
            order
        )
            + [0, 0, 0, 0, 0, 0]
        // Eight bytes of header and an empty directory always read.
        // swiftlint:disable:next force_try
        return EXIFBlockEditor(try! EXIFBlock(bytes))
    }

    var hasChanges: Bool {
        !changes.values.allSatisfy(\.isEmpty) || !replaced.isEmpty || !removed.isEmpty
    }

    /// Sets `tag` in the directory `kind`, creating the EXIF or GPS directory where the block has none;
    /// `nil` removes it.
    mutating func set(_ value: Value?, tag: UInt16, in kind: EXIFBlock.DirectoryKind) {
        changes[kind, default: [:]].updateValue(value, forKey: tag)
    }

    /// Writes the directory `kind` whole from `entries`, the old one's bytes cleared: a new place
    /// replaces the old GPS record, whose time, direction and accuracy describe the old one.
    mutating func replace(_ kind: EXIFBlock.DirectoryKind, with entries: [UInt16: Value]) throws(
        Failure
    ) {
        guard kind == .gps else { throw .unsupportedDirectory }
        replaced[kind] = entries
        removed.remove(kind)
        changes[kind] = nil
    }

    /// Removes the directory `kind`, its pointer and every byte of it.
    mutating func remove(_ kind: EXIFBlock.DirectoryKind) throws(Failure) {
        guard kind == .gps else { throw .unsupportedDirectory }
        removed.insert(kind)
        replaced[kind] = nil
        changes[kind] = nil
    }

    // MARK: - Building

    enum Planned {
        /// An entry as stored, its four bytes unchanged.
        case keep(EXIFBlock.Entry)
        /// A pointer to a directory the edit places, keeping the stored entry's type where there is one.
        case pointer(tag: UInt16, type: UInt16, target: EXIFBlock.DirectoryKind)
        case new(tag: UInt16, value: Value)

        var tag: UInt16 {
            switch self {
            case let .keep(entry): entry.tag
            case let .pointer(tag, _, _), let .new(tag, _): tag
            }
        }
    }

    /// The block with the edit in it, or the original's bytes where the edit changes nothing.
    func build() -> [UInt8] {
        guard hasChanges else { return original.bytes }
        let (edits, primary) = edits(after: BlockEdits(originalCount: original.bytes.count))
        var bytes = original.bytes
        edits.apply(to: &bytes)
        bytes.replaceSubrange(4..<8, with: EXIFBlock.bytes(of: UInt32(primary), order))
        return bytes
    }

    /// `earlier` with what this edit writes over the block and after its end, and where the primary
    /// directory then lies, for the caller to point at: a TIFF's page is named by the page before it.
    ///
    /// `shared` is bytes something outside the directories this edits also uses, which nothing may clear.
    /// `next` is what the primary directory names after it where that has moved.
    func edits(
        after earlier: BlockEdits,
        keeping shared: [Range<Int>] = [],
        next: UInt32? = nil
    ) -> (edits: BlockEdits, primary: Int) {
        var builder = Builder(
            original: original,
            edits: earlier,
            next: next ?? original.directories[.primary]?.next ?? 0
        )
        let plans = plannedDirectories()
        let changed = changedKinds(plans)
        builder.clear(
            changed: changed,
            plans: plans,
            removed: removed,
            keptRanges: keptRanges(plans) + shared
        )
        // Each table and value that still fits where it was claims that place first, so nothing else
        // placed before it takes it: IFD0 stays after the header, as old readers expect.
        for kind in [EXIFBlock.DirectoryKind.primary, .exif, .gps] where changed.contains(kind) {
            guard let plan = plans[kind] else { continue }
            builder.claimOldPlaces(of: plan, kind: kind)
        }
        var offsets: [EXIFBlock.DirectoryKind: UInt32] = [:]
        for kind in [EXIFBlock.DirectoryKind.gps, .exif, .primary] where changed.contains(kind) {
            guard let plan = plans[kind] else { continue }
            offsets[kind] = builder.write(plan: plan, kind: kind, pointers: offsets)
        }
        let stored = original.directories[.primary]?.offset ?? 0
        return (builder.edits, offsets[.primary].map(Int.init) ?? stored)
    }

    /// Each directory's entries after the edit, `nil` for one that is gone.
    private func plannedDirectories() -> [EXIFBlock.DirectoryKind: [Planned]] {
        var plans: [EXIFBlock.DirectoryKind: [Planned]] = [:]
        for kind in EXIFBlock.DirectoryKind.allCases where !removed.contains(kind) {
            var planned: [Planned]
            if let entries = replaced[kind] {
                planned = entries.map { Planned.new(tag: $0.key, value: $0.value) }
                    .sorted { $0.tag < $1.tag }
            } else {
                guard original.directories[kind] != nil || !(changes[kind] ?? [:]).isEmpty else { continue }
                planned = (original.directories[kind]?.entries ?? []).map(Planned.keep)
                for (tag, value) in changes[kind] ?? [:] {
                    planned.removeAll { $0.tag == tag }
                    if let value { Self.insert(.new(tag: tag, value: value), into: &planned) }
                }
            }
            plans[kind] = planned
        }
        // The pointers follow the directories: present where the directory is, gone where it is not.
        let pointers: [(EXIFBlock.DirectoryKind, UInt16)] = [
            (.exif, EXIFBlock.PointerTag.exif), (.gps, EXIFBlock.PointerTag.gps)
        ]
        for (child, tag) in pointers {
            var primary = plans[.primary] ?? []
            let stored = original.entry(tag, in: .primary)
            primary.removeAll { $0.tag == tag }
            if plans[child] != nil {
                Self.insert(
                    .pointer(tag: tag, type: stored?.type ?? 4, target: child),
                    into: &primary
                )
            }
            plans[.primary] = primary
        }
        return plans
    }

    /// The directories written again: those the edit names, and the primary one whenever a directory
    /// it points at is.
    private func changedKinds(_ plans: [EXIFBlock.DirectoryKind: [Planned]]) -> Set<
        EXIFBlock.DirectoryKind
    > {
        var changed: Set<EXIFBlock.DirectoryKind> = removed.union(replaced.keys)
        for (kind, tags) in changes where !tags.isEmpty {
            changed.insert(kind)
        }
        if changed.contains(.gps) || changed.contains(.exif) { changed.insert(.primary) }
        return changed.intersection([.primary, .exif, .gps])
    }

    /// The bytes still referenced after the edit, which nothing may clear: the header, every table the
    /// edit leaves alone, every value of an entry it keeps, and the thumbnail's picture.
    private func keptRanges(_ plans: [EXIFBlock.DirectoryKind: [Planned]]) -> [Range<Int>] {
        var ranges: [Range<Int>] = [0..<8]
        let changed = changedKinds(plans)
        for (kind, directory) in original.directories where !changed.contains(kind) {
            ranges.append(directory.tableRange)
            ranges += directory.entries.compactMap(original.valueRange(of:))
        }
        for planned in plans.values.joined() {
            if case let .keep(entry) = planned, let range = original.valueRange(of: entry) {
                ranges.append(range)
            }
        }
        if let start = original.integer(0x0201, in: .thumbnail),
           let length = original.integer(0x0202, in: .thumbnail),
           start < original.bytes.count {
            ranges.append(start..<min(original.bytes.count, start + length))
        }
        return ranges
    }

    private static func insert(_ entry: Planned, into planned: inout [Planned]) {
        let index = planned.firstIndex { $0.tag > entry.tag } ?? planned.endIndex
        planned.insert(entry, at: index)
    }
}
