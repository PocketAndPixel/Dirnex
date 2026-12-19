import Foundation

/// An M4A's other tags written into iTunes' items (PLAN.md §M46 ▸ Slice 14).
///
/// **A changed item stays the item it was**, its `data` box written again in the type it had: `tmpo` keeps
/// a whole number in two bytes. **A new one goes in the item its name has** (`BPM` in `tmpo`), and
/// otherwise in a freeform `----` item of iTunes' own namespace, which lists under the name given it. A
/// value the item cannot hold, such as 120.5 for `tmpo`, goes in a freeform one too rather than being
/// refused or rounded. So does a new value for `gnre`, a genre by its number, which lists by its name.
extension MP4Edit {
    /// The items as the reader sorts them, `©enc` among them where the reader lists it: after the rest, and
    /// only beside a `©too`, which is the encoder then (`MP4Metadata`).
    func entries(_ items: [Box], reader: inout MP4BoxReader) throws -> [SoundTagEntry] {
        let hasEncoder = items.contains { $0.type == "©too" }
        return try items.map { item in
            guard item.type == "©enc", hasEncoder else { return try entry(item, reader: &reader) }
            // Read as an item whose text the reader lists, since it keeps this one's apart.
            var lyrics = try entry(item, as: "©lyr", reader: &reader)
            lyrics.listedName = "ENCODEDBY"
            lyrics.isListedLast = true
            return lyrics
        }
    }

    /// The bytes that take the place of `item`, sorted as `entry`, once `change` is made.
    func rewritten(
        _ item: Box,
        entry: SoundTagEntry,
        change: SoundOtherTagsPlan.Change
    ) throws -> [UInt8] {
        var kept: [UInt8] = []
        var keepsValue = false
        var apart: [UInt8] = []
        var next = 0
        for child in children(of: item) {
            let stored = Array(bytes[child.start..<child.end])
            guard child.type == "data", try holdsListed(child, of: item),
                  change.values.indices.contains(next)
            else {
                kept += stored
                keepsValue = keepsValue || child.type == "data"
                continue
            }
            let value = change.values[next]
            let isSame = value == entry.values[next]
            next += 1
            guard let value else { continue }
            if isSame {
                kept += stored
                keepsValue = true
            } else if item.type != "gnre", let data = Self.data(value, like: stored) {
                kept += data
                keepsValue = true
            } else {
                apart += Self.freeform(entry.listedName, value)
            }
        }
        let same = keepsValue ? Self.box(item.type, kept).bytes : []
        return same + apart + change.renamed.flatMap(Self.item)
    }

    /// Whether the `data` box `child` of `item` holds a value the reader lists, asked of the reader itself
    /// with the item's other `data` boxes left out.
    private func holdsListed(_ child: Box, of item: Box) throws -> Bool {
        let others = children(of: item).filter { $0.type != "data" }.flatMap { bytes[
            $0.start..<$0.end
        ] }
        let alone = MP4Edit(bytes: Self.box("moov", Self.box(
            item.type == "©enc" ? "©lyr" : item.type,
            others + bytes[child.start..<child.end]
        ).bytes).bytes)
        var reader = MP4BoxReader(source: DataByteSource(Data(alone.bytes)))
        guard let only = alone.children(of: nil).first else { return false }
        return try !alone.entry(only, reader: &reader).values.isEmpty
    }

    // MARK: - Writing

    /// The item for a tag added under a name, or renamed to it.
    static func item(for tag: MediaTagEntry) -> [UInt8] {
        guard let type = SoundOtherTags.Form.mpeg4.places[tag.name] else { return freeform(
            tag.name,
            tag.value
        ) }
        guard let number = numbers[type] else {
            return box(type, data(type: 1, Array(tag.value.utf8))).bytes
        }
        guard let value = whole(tag.value), number.range.contains(value) else {
            return freeform(tag.name, tag.value)
        }
        return box(type, data(type: 21, bigEndian(value, count: number.bytes))).bytes
    }

    /// The items iTunes keeps as a signed number, with the bytes it gives each and what they take. The two
    /// flags are 0 or 1.
    private static let numbers: [String: (bytes: Int, range: ClosedRange<Int>)] = [
        "tmpo": (2, 0...32767), "cpil": (1, 0...1), "pgap": (1, 0...1), "stik": (1, 0...127)
    ]

    /// A freeform item: iTunes' namespace, the name, and the value in UTF-8.
    private static func freeform(_ name: String, _ value: String) -> [UInt8] {
        let version: [UInt8] = [0, 0, 0, 0]
        let body = box("mean", version + Array("com.apple.iTunes".utf8)).bytes
            + box("name", version + Array(name.utf8)).bytes
            + data(type: 1, Array(value.utf8))
        return box("----", body).bytes
    }

    /// A `data` box holding `value` in the type and width of `stored`, or `nil` where that is a number and
    /// the value is not one that fits. A text goes in UTF-8, whatever it was in.
    private static func data(_ value: String, like stored: [UInt8]) -> [UInt8]? {
        let type = stored[9..<12].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        if type == 1 || type == 2 { return data(type: 1, Array(value.utf8)) }
        let width = stored.count - 16
        guard let number = whole(value), (1...8).contains(width) else { return nil }
        let bits = 8 * width
        let largest = type == 21 || width == 8 ? Int.max >> (64 - bits) : (1 << bits) - 1
        let smallest = type == 21 ? -largest - 1 : 0
        guard (smallest...largest).contains(number) else { return nil }
        return data(type: type, bigEndian(number, count: width))
    }

    /// A whole number in digits, with a minus where it has one, written as the reader gives it back: "007"
    /// is none, since it would read as "7".
    private static func whole(_ text: String) -> Int? {
        Int(text).flatMap { String($0) == text ? $0 : nil }
    }

    private static func bigEndian(_ value: Int, count: Int) -> [UInt8] {
        (0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }
}
