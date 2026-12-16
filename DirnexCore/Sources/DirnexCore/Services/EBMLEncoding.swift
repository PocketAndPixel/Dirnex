import Foundation

/// Writing EBML (RFC 8794), for an edit of a Matroska file's head (PLAN.md §M46 ▸ Slice 4).
enum EBMLEncoding {
    static let voidID: UInt32 = 0xEC
    static let crc32ID: UInt32 = 0xBF

    /// An ID's bytes, length marker included, as IDs are written down.
    static func idBytes(_ id: UInt32) -> [UInt8] {
        let length = max(1, (32 - id.leadingZeroBitCount + 7) / 8)
        return (0..<length).map { UInt8(truncatingIfNeeded: id >> (8 * UInt32(length - 1 - $0))) }
    }

    /// The largest size `width` bytes hold. All ones means "unknown", so it is one less than all ones.
    static func largestSize(width: Int) -> UInt64 {
        width >= 8 ? (UInt64(1) << 56) - 2 : (UInt64(1) << (7 * UInt64(width))) - 2
    }

    /// The fewest bytes that hold `size`.
    static func minimalWidth(_ size: UInt64) -> Int {
        (1...8).first { size <= largestSize(width: $0) } ?? 8
    }

    /// `size` as a size field `width` bytes long, which must hold it.
    static func sizeBytes(_ size: UInt64, width: Int) -> [UInt8] {
        let marked = size | (UInt64(1) << (7 * UInt64(width)))
        return (0..<width).map { UInt8(truncatingIfNeeded: marked >> (8 * UInt64(width - 1 - $0))) }
    }

    /// An unsigned integer's data in `width` bytes when they hold it, else in as few as hold it. A
    /// value written wider than it needs keeps the element's length, which is what lets a position in
    /// a `SeekHead` or `Cues` change without moving anything after it.
    static func unsignedData(_ value: UInt64, width: Int? = nil) -> [UInt8] {
        let needed = max(1, (64 - value.leadingZeroBitCount + 7) / 8)
        let length = max(needed, min(width ?? 0, 8))
        return (0..<length).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64(length - 1 - $0))) }
    }

    /// A `Void` element exactly `length` bytes long, its data zeros; `nil` for a length of 1, which no
    /// element can have. An ID and a size take two bytes at the least.
    static func void(length: Int) -> [UInt8]? {
        guard length >= 2 else { return nil }
        for width in 1...8 {
            let data = length - 1 - width
            guard data >= 0 else { return nil }
            if UInt64(data) <= largestSize(width: width) {
                return [UInt8(voidID)] + sizeBytes(UInt64(data), width: width)
                    + [UInt8](repeating: 0, count: data)
            }
        }
        return nil
    }

    /// The width of the size field in an element's header that starts `bytes`.
    static func sizeWidth(ofHeader bytes: ArraySlice<UInt8>) -> Int? {
        guard let id = EBMLReader.variableInteger(bytes, keepingMarker: true),
              let size = EBMLReader.variableInteger(bytes.dropFirst(id.length), keepingMarker: false)
        else { return nil }
        return size.length
    }

    /// The element `bytes` hold, its size field written one byte wider: the same element, one byte
    /// longer. `nil` where the field is eight bytes already.
    static func widened(_ bytes: [UInt8]) -> [UInt8]? {
        guard let id = EBMLReader.variableInteger(bytes[...], keepingMarker: true),
              let size = EBMLReader.variableInteger(bytes.dropFirst(id.length), keepingMarker: false),
              !size.isUnknown, size.length < 8
        else { return nil }
        return Array(bytes.prefix(id.length)) + sizeBytes(size.value, width: size.length + 1)
            + bytes.dropFirst(id.length + size.length)
    }
}

/// An EBML element read for editing: its ID, the width its size was written in, and either its data or
/// its children, down to the depth the edit needs. Everything below that depth is kept as the bytes
/// the file had, so an element the edit does not change is written back byte for byte.
struct EBMLNode: Equatable {
    enum Payload: Equatable {
        case data([UInt8])
        case children([EBMLNode])
    }

    var id: UInt32
    /// The width of the size field the file wrote, kept while the size still fits in it. A size written
    /// wider than it needs is room left to grow, and writing it narrower would move what follows.
    var sizeWidth: Int
    var payload: Payload

    init(id: UInt32, sizeWidth: Int = 1, payload: Payload) {
        self.id = id
        self.sizeWidth = sizeWidth
        self.payload = payload
    }

    /// A leaf holding `data`, its size as short as it can be.
    static func leaf(_ id: UInt32, _ data: [UInt8]) -> EBMLNode {
        EBMLNode(id: id, sizeWidth: 1, payload: .data(data))
    }

    /// Reads `element`, opening the master elements whose IDs are in `opening` into children and keeping
    /// every other element as its data. A master's `CRC-32` is kept as its first child and worked out
    /// again when the master is written (``encoded``), as FFmpeg's muxer writes one into every level-one
    /// element. One anywhere else, or not four bytes long, is not a sum this code knows how to keep, and
    /// throws `MatroskaEditRefusal.checksummed`.
    static func read(
        _ element: EBMLElement,
        opening: Set<UInt32>,
        with reader: inout EBMLReader
    ) throws -> EBMLNode {
        let width = Int(element.dataOffset - element.offset) - EBMLEncoding.idBytes(element.id).count
        guard opening.contains(element.id) else {
            let data = try reader.data(of: element, limit: MatroskaFile.headElementLimit)
            return EBMLNode(id: element.id, sizeWidth: width, payload: .data(Array(data)))
        }
        var children: [EBMLNode] = []
        for child in try reader.children(of: element) {
            let node = try read(child, opening: opening, with: &reader)
            if node.id == EBMLEncoding.crc32ID, !children.isEmpty || node.data.count != 4 {
                throw MatroskaEditRefusal.checksummed
            }
            children.append(node)
        }
        return EBMLNode(id: element.id, sizeWidth: width, payload: .children(children))
    }

    /// The length of the data, each child's worked out once: a size that asked for its children's
    /// lengths twice at every level would cost twice as much again for every level down, and `Cues` are
    /// four deep.
    var dataLength: Int {
        switch payload {
        case let .data(data): data.count
        case let .children(children): children.reduce(0) { $0 + $1.encodedLength }
        }
    }

    /// The size field's width as it will be written: the file's, while it holds the size.
    var writtenSizeWidth: Int {
        writtenSizeWidth(for: dataLength)
    }

    private func writtenSizeWidth(for length: Int) -> Int {
        UInt64(length) <= EBMLEncoding.largestSize(width: sizeWidth)
            ? sizeWidth : EBMLEncoding.minimalWidth(UInt64(length))
    }

    var encodedLength: Int {
        let length = dataLength
        return EBMLEncoding.idBytes(id).count + writtenSizeWidth(for: length) + length
    }

    /// The element written out. The children are written first and the size is taken from their bytes,
    /// so nothing is measured twice.
    var encoded: [UInt8] {
        var bytes: [UInt8] = []
        append(to: &bytes)
        return bytes
    }

    private func append(to bytes: inout [UInt8]) {
        let data = encodedData
        bytes += EBMLEncoding.idBytes(id)
        bytes += EBMLEncoding.sizeBytes(UInt64(data.count), width: writtenSizeWidth(for: data.count))
        bytes += data
    }

    /// The data: the leaf's bytes, or each child written out. A `CRC-32` first child is given the sum of
    /// the children after it, as RFC 8794 §11.3.1 has it: the IEEE CRC-32 of those bytes, stored
    /// little-endian.
    private var encodedData: [UInt8] {
        switch payload {
        case let .data(data):
            return data
        case let .children(children):
            guard let first = children.first, first.id == EBMLEncoding.crc32ID else {
                var bytes: [UInt8] = []
                for child in children {
                    child.append(to: &bytes)
                }
                return bytes
            }
            var rest: [UInt8] = []
            for child in children.dropFirst() {
                child.append(to: &rest)
            }
            let sum = CRC32.checksum(of: Data(rest))
            var bytes = EBMLEncoding.idBytes(first.id)
            bytes += EBMLEncoding.sizeBytes(4, width: first.writtenSizeWidth(for: 4))
            bytes += (0..<4).map { UInt8(truncatingIfNeeded: sum >> (8 * UInt32($0))) }
            return bytes + rest
        }
    }

    // MARK: - Children

    var children: [EBMLNode] {
        if case let .children(children) = payload { return children }
        return []
    }

    var data: [UInt8] {
        if case let .data(data) = payload { return data }
        return []
    }

    /// The data of the first child with `id`.
    func childData(_ id: UInt32) -> [UInt8]? {
        children.first { $0.id == id }?.data
    }

    /// The first child with `id`, read as an unsigned integer; `nil` when there is none or it is empty.
    func unsigned(_ id: UInt32) -> UInt64? {
        guard let data = childData(id), !data.isEmpty, data.count <= 8 else { return nil }
        return data.reduce(0) { $0 << 8 | UInt64($1) }
    }

    func hasChild(_ id: UInt32) -> Bool {
        children.contains { $0.id == id }
    }

    /// Changes every child with `id`, in place.
    mutating func updateChildren(_ id: UInt32, _ change: (inout EBMLNode) -> Void) {
        updateChildren(where: { $0.id == id }, change: change)
    }

    /// Changes every child the predicate picks, in place.
    mutating func updateChildren(where picks: (EBMLNode) -> Bool, change: (inout EBMLNode) -> Void) {
        guard case var .children(children) = payload else { return }
        for index in children.indices where picks(children[index]) {
            change(&children[index])
        }
        payload = .children(children)
    }

    /// Gives every child with `id` the data `data`, or adds one at the end when there is none.
    mutating func setChild(_ id: UInt32, data: [UInt8]) {
        guard case var .children(children) = payload else { return }
        if children.contains(where: { $0.id == id }) {
            for index in children.indices where children[index].id == id {
                children[index].payload = .data(data)
            }
        } else {
            children.append(.leaf(id, data))
        }
        payload = .children(children)
    }

    /// Removes every child with `id`.
    mutating func removeChildren(_ id: UInt32) {
        guard case let .children(children) = payload else { return }
        payload = .children(children.filter { $0.id != id })
    }

    /// Sets a string child, or removes it for `nil`.
    mutating func setString(_ id: UInt32, _ value: String?) {
        if let value, !value.isEmpty {
            setChild(id, data: Array(value.utf8))
        } else {
            removeChildren(id)
        }
    }

    /// Sets an unsigned child to `value`, written in the width it had. A child the file left out, and
    /// so read as `defaultValue`, is added only when `value` differs from it.
    mutating func setUnsigned(_ id: UInt32, _ value: UInt64, default defaultValue: UInt64) {
        guard hasChild(id) else {
            if value != defaultValue { setChild(id, data: EBMLEncoding.unsignedData(value)) }
            return
        }
        updateChildren(id) { child in
            child.payload = .data(EBMLEncoding.unsignedData(value, width: child.data.count))
        }
    }
}
