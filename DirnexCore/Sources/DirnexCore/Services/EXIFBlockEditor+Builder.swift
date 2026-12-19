/// The writing half of ``EXIFBlockEditor`` (PLAN.md §M46 ▸ Slice 5): where each new table and value
/// goes in the block's bytes.
extension EXIFBlockEditor {
    /// What the edit writes, as it is being made.
    struct Builder {
        let original: EXIFBlock
        /// What was written before this, and what this writes.
        private(set) var edits: BlockEdits
        /// What the primary directory names after it.
        private let next: UInt32
        /// Ranges of the old block the edit has given back, which a value or a table of the same entry
        /// or directory may take again.
        private var free: [Range<Int>] = []
        /// Where a directory's new table goes because its old one was there and it still fits.
        private var claimedTables: [EXIFBlock.DirectoryKind: Int] = [:]
        /// Where an entry's new value goes, by directory and tag, for the same reason.
        private var claimedValues: [EXIFBlock.DirectoryKind: [UInt16: Int]] = [:]

        init(original: EXIFBlock, edits: BlockEdits, next: UInt32) {
            self.original = original
            self.edits = edits
            self.next = next
        }

        /// Clears what the edit no longer references.
        mutating func clear(
            changed: Set<EXIFBlock.DirectoryKind>,
            plans: [EXIFBlock.DirectoryKind: [Planned]],
            removed: Set<EXIFBlock.DirectoryKind>,
            keptRanges: [Range<Int>]
        ) {
            var cleared: [Range<Int>] = []
            for kind in changed {
                guard let directory = original.directories[kind] else { continue }
                cleared.append(directory.tableRange)
                let kept = Set((plans[kind] ?? []).compactMap { planned -> UInt16? in
                    if case let .keep(entry) = planned { return entry.tag }
                    return nil
                })
                for entry in directory.entries where !kept.contains(entry.tag) || removed.contains(
                    kind
                ) {
                    if let range = original.valueRange(of: entry) { cleared.append(range) }
                }
            }
            // A last directory may be written without its next pointer, and its table then runs past the
            // block's end by the pointer's four bytes.
            let block = 0..<original.bytes.count
            for range in Self.merged(cleared) {
                for part in Self.subtract(keptRanges, from: range.clamped(to: block)) where !part.isEmpty {
                    edits.clear(part)
                    free.append(part)
                }
            }
        }

        /// Claims the old table of `kind` for its new one, and each new value's old place for it, where
        /// the new one is no larger and the edit gave the place back.
        mutating func claimOldPlaces(of plan: [Planned], kind: EXIFBlock.DirectoryKind) {
            if let directory = original.directories[kind], 6 + 12 * plan.count <= directory.tableRange.count,
               claim(directory.offset..<(directory.offset + 6 + 12 * plan.count)) {
                claimedTables[kind] = directory.offset
            }
            for case let .new(tag, value) in plan where value.bytes.count > 4 {
                guard let entry = original.entry(tag, in: kind), let range = original.valueRange(
                          of: entry
                      ),
                      value.bytes.count <= range.count,
                      claim(range.lowerBound..<(range.lowerBound + value.bytes.count))
                else { continue }
                claimedValues[kind, default: [:]][tag] = range.lowerBound
            }
        }

        /// Takes `range` out of the free space, `true` where all of it was free.
        private mutating func claim(_ range: Range<Int>) -> Bool {
            guard let index = free.firstIndex(
                where: { $0.lowerBound <= range.lowerBound && range.upperBound <= $0.upperBound }
            )
            else { return false }
            let whole = free.remove(at: index)
            free += [whole.lowerBound..<range.lowerBound, range.upperBound..<whole.upperBound].filter { $0.count > 1 }
            return true
        }

        /// Writes `plan` as the directory `kind` and answers where its table went.
        mutating func write(
            plan: [Planned],
            kind: EXIFBlock.DirectoryKind,
            pointers: [EXIFBlock.DirectoryKind: UInt32]
        ) -> UInt32 {
            let order = original.order
            var table = EXIFBlock.bytes(of: UInt16(plan.count), order)
            var pending: [PendingValue] = []
            for planned in plan {
                switch planned {
                case let .keep(entry):
                    table += EXIFBlock.bytes(of: entry.tag, order) + EXIFBlock.bytes(
                        of: entry.type,
                        order
                    )
                        + EXIFBlock.bytes(of: entry.count, order) + entry.field
                case let .pointer(tag, type, target):
                    let offset = pointers[target] ?? original.directories[target].map { UInt32(
                        $0.offset
                    ) } ?? 0
                    table += EXIFBlock.bytes(of: tag, order) + EXIFBlock.bytes(of: type, order)
                        + EXIFBlock.bytes(of: UInt32(1), order) + EXIFBlock.bytes(of: offset, order)
                case let .new(tag, value):
                    table += EXIFBlock.bytes(of: tag, order) + EXIFBlock.bytes(of: value.type, order)
                        + EXIFBlock.bytes(of: value.count, order)
                    if value.bytes.count <= 4 {
                        table += value.bytes + [UInt8](repeating: 0, count: 4 - value.bytes.count)
                    } else {
                        pending.append(
                            PendingValue(entryAt: table.count, tag: tag, value: value.bytes)
                        )
                        table += [0, 0, 0, 0]
                    }
                }
            }
            table += EXIFBlock.bytes(of: kind == .primary ? next : 0, order)
            // The table's place is taken before its values', which then cannot take it.
            let tableOffset = claimedTables[kind] ?? place(table)
            for item in pending {
                let claimed = claimedValues[kind]?[item.tag]
                let offset = claimed ?? place(item.value)
                if claimed != nil { edits.write(item.value, at: offset) }
                let field = item.entryAt..<(item.entryAt + 4)
                table.replaceSubrange(field, with: EXIFBlock.bytes(of: UInt32(offset), order))
            }
            edits.write(table, at: tableOffset)
            return UInt32(tableOffset)
        }

        /// Puts `data` in a range the edit gave back where one is large enough, else after the end, and
        /// answers where. TIFF wants every value on an even offset.
        private mutating func place(_ data: [UInt8]) -> Int {
            if let index = free.firstIndex(
                where: { $0.upperBound - Self.even($0.lowerBound) >= data.count }
            ) {
                let range = free.remove(at: index)
                let start = Self.even(range.lowerBound)
                edits.write(data, at: start)
                if range.upperBound - (start + data.count) > 1 {
                    free.append((start + data.count)..<range.upperBound)
                }
                return start
            }
            return edits.append(data)
        }

        private static func even(_ offset: Int) -> Int {
            offset + offset % 2
        }

        /// `ranges` joined where they meet or overlap, in order.
        static func merged(_ ranges: [Range<Int>]) -> [Range<Int>] {
            var result: [Range<Int>] = []
            for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                if let last = result.last, range.lowerBound <= last.upperBound {
                    result[result.count - 1] = last.lowerBound..<max(
                        last.upperBound,
                        range.upperBound
                    )
                } else {
                    result.append(range)
                }
            }
            return result
        }

        /// The parts of `range` that none of `kept` covers.
        static func subtract(_ kept: [Range<Int>], from range: Range<Int>) -> [Range<Int>] {
            var parts = [range]
            for cut in kept {
                parts = parts.flatMap { part -> [Range<Int>] in
                    guard part.overlaps(cut) else { return [part] }
                    return [
                        part.lowerBound..<max(part.lowerBound, cut.lowerBound),
                        min(part.upperBound, cut.upperBound)..<part.upperBound
                    ]
                    .filter { !$0.isEmpty }
                }
            }
            return parts
        }
    }
}

/// A value placed after its table, and the field in the table that points at it.
private struct PendingValue {
    let entryAt: Int
    let tag: UInt16
    let value: [UInt8]
}
