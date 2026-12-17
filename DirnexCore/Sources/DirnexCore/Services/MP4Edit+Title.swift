import Foundation

/// A film's title edited in its `moov` (PLAN.md §M46 ▸ Slice 7), in every form the reader takes one from
/// (`MP4Metadata`): QuickTime's old text atom `udta/©nam`, iTunes' item `©nam`, and QuickTime's keyed item
/// `com.apple.quicktime.title`.
///
/// The reader ranks all three alike and shows every value they hold, so a title is written into every
/// one the file has: the first entry of each form takes the new title in that form's own shape, and the
/// rest go. A film with no title gets one in the form its kind of file keeps: a keyed item where it has
/// keyed items, as an iPhone's and AVFoundation's have, an old text atom in a MOV, as FFmpeg's has, and
/// iTunes' item in an MP4, as FFmpeg's has.
extension MP4Edit {
    static let titleKey = "com.apple.quicktime.title"

    /// Gives the film the title `title`, or none for `nil`, and answers the names the reader may no longer
    /// list among its other tags. `quickTime` says the file is a MOV, by its brand.
    mutating func setTitle(_ title: String?, quickTime: Bool) throws -> Set<String> {
        let text = title.map { Array($0.utf8) }
        var held = try rewriteOldText(title)
        for inUserData in [true, false] {
            guard let meta = meta(inUserData: inUserData) else { continue }
            if child("keys", of: meta.box) != nil {
                held = try rewriteKeyed(text, inUserData: inUserData) || held
            } else {
                let items = try rewrite(
                    { $0.items(inUserData: inUserData, named: "©nam") },
                    replacement: { _, _ in text.map { Self.box("©nam", Self.data(type: 1, $0)).bytes } }
                )
                held = items != nil || held
            }
        }
        if !held, let text {
            let keyed = [true, false].first { inUserData in
                meta(inUserData: inUserData).map { child("keys", of: $0.box) != nil } == true
            }
            if let keyed {
                try addKeyed(text, inUserData: keyed)
            } else if quickTime {
                try addToUserData(Self.oldText(text, language: Self.undetermined))
            } else {
                try addItem(Self.box("©nam", Self.data(type: 1, text)).bytes)
            }
        }
        return ["©nam", Self.titleKey]
    }

    /// The `meta` box in `moov/udta`, or in `moov` itself, with the boxes it lies in.
    private func meta(inUserData: Bool) -> (box: Box, ancestors: [Box])? {
        if inUserData {
            guard let userData = child("udta", of: root), let meta = child("meta", of: userData) else { return nil }
            return (meta, [root, userData])
        }
        return child("meta", of: root).map { ($0, [root]) }
    }

    /// The items named `type` in a `meta` box's `ilst`, with the boxes they lie in.
    private func items(inUserData: Bool, named type: String) -> (entries: [Box], ancestors: [Box])? {
        guard let (meta, outer) = meta(inUserData: inUserData), let list = child("ilst", of: meta) else {
            return nil
        }
        return (children(of: list).filter { $0.type == type }, outer + [meta, list])
    }

    /// Replaces the entries `find` answers: the first with what `replacement` makes of it, where there is
    /// a title, and every other with nothing. Answers `nil` where there were none.
    @discardableResult
    private mutating func rewrite(
        _ find: (MP4Edit) -> (entries: [Box], ancestors: [Box])?,
        replacement: (MP4Edit, Box) throws -> [UInt8]?
    ) throws -> Bool? {
        guard let first = find(self)?.entries.first else { return nil }
        let new = try replacement(self, first)
        let keep = new == nil ? 0 : 1
        while let found = find(self), found.entries.count > keep, let last = found.entries.last {
            try splice(last.start..<last.end, with: [], ancestors: found.ancestors)
        }
        if let new, let found = find(self), let first = found.entries.first {
            try splice(first.start..<first.end, with: new, ancestors: found.ancestors)
        }
        return true
    }

    // MARK: - Old text atoms

    /// 'und', packed as `mdhd` packs a language: what an old text atom says when it says no language, with
    /// its text in UTF-8.
    static let undetermined: UInt16 = 0x55C4

    /// `udta/©nam` given `title`: in a `data` box where the atom held one, otherwise as one string in the
    /// first string's language. A Macintosh language keeps its text in Mac OS Roman, so a title that has
    /// no spelling there is written in UTF-8 with no language.
    private mutating func rewriteOldText(_ title: String?) throws -> Bool {
        let find = { (edit: MP4Edit) -> (entries: [Box], ancestors: [Box])? in
            guard let userData = edit.child("udta", of: edit.root) else { return nil }
            return (edit.children(of: userData).filter { $0.type == "©nam" }, [edit.root, userData])
        }
        return try rewrite(find) { edit, atom -> [UInt8]? in
            guard let title else { return nil }
            if atom.end - atom.bodyStart >= 8, edit.fourCC(at: atom.bodyStart + 4) == "data" {
                return Self.box("©nam", Self.data(type: 1, Array(title.utf8))).bytes
            }
            let language = atom.end - atom.bodyStart >= 4
                ? UInt16(edit.be32(at: atom.bodyStart) & 0xFFFF) : Self.undetermined
            if language < 0x400, let roman = title.data(using: .macOSRoman) {
                return try Self.oldText([UInt8](roman), language: language)
            }
            return try Self.oldText(
                Array(title.utf8),
                language: language < 0x400 ? Self.undetermined : language
            )
        } ?? false
    }

    /// An old text atom holding one string: its length and language in 16 bits each, then its bytes.
    private static func oldText(_ text: [UInt8], language: UInt16) throws -> [UInt8] {
        guard text.count <= 0xFFFF else { throw MP4FilmEditRefusal.textTooLong }
        let head = [
            UInt8(text.count >> 8),
            UInt8(text.count & 0xFF),
            UInt8(language >> 8),
            UInt8(language & 0xFF)
        ]
        return box("©nam", head + text).bytes
    }

    // MARK: - Keyed items

    /// The keyed items that hold a title: the numbers `keys` gives `com.apple.quicktime.title`, counted
    /// from one.
    private func keyedTitles(inUserData: Bool) -> (entries: [Box], ancestors: [Box])? {
        guard let (meta, outer) = meta(inUserData: inUserData), let keys = child("keys", of: meta),
              let list = child("ilst", of: meta)
        else { return nil }
        let names = MP4Metadata.keys(Data(bytes[keys.bodyStart..<keys.end]))
        let numbers = Set(names.indices.filter { names[$0] == Self.titleKey }.map { $0 + 1 })
        let entries = children(of: list).filter { item in
            numbers.contains(item.type.unicodeScalars.reduce(0) { $0 << 8 | Int($1.value & 0xFF) })
        }
        return (entries, outer + [meta, list])
    }

    private mutating func rewriteKeyed(_ text: [UInt8]?, inUserData: Bool) throws -> Bool {
        try rewrite(
            { $0.keyedTitles(inUserData: inUserData) },
            replacement: { _, item in text.map { Self.box(item.type, Self.data(type: 1, $0)).bytes } }
        ) ?? false
    }

    /// A title added to keyed items that have none: its key added to `keys`, and its item to `ilst`.
    private mutating func addKeyed(_ text: [UInt8], inUserData: Bool) throws {
        guard let (meta, outer) = meta(inUserData: inUserData), let keys = child("keys", of: meta),
              keys.end - keys.bodyStart >= 8
        else { throw MP4FilmEditRefusal.unusualLayout }
        let count = Int(be32(at: keys.bodyStart + 4))
        let key = Array(Self.titleKey.utf8)
        let entry = [UInt8](Self.box("mdta", key).bytes)
        try splice(keys.end..<keys.end, with: entry, ancestors: outer + [meta, keys])
        let number = count + 1
        for index in 0..<4 {
            bytes[keys.bodyStart + 4 + index] = UInt8(number >> (24 - 8 * index) & 0xFF)
        }
        let type = String(String.UnicodeScalarView(
            [24, 16, 8, 0].map { Unicode.Scalar(UInt8(number >> $0 & 0xFF)) }
        ))
        let item = Self.box(type, Self.data(type: 1, text)).bytes
        guard let (meta, outer) = self.meta(inUserData: inUserData) else { throw MP4FilmEditRefusal.unusualLayout }
        if let list = child("ilst", of: meta) {
            let at = children(of: list).last?.end ?? list.bodyStart
            try splice(at..<at, with: item, ancestors: outer + [meta, list])
        } else {
            try splice(
                meta.end..<meta.end,
                with: Self.box("ilst", item).bytes,
                ancestors: outer + [meta]
            )
        }
    }

    // MARK: - Adding

    /// `atom` added at the end of `moov/udta`, which is made where there is none.
    private mutating func addToUserData(_ atom: [UInt8]) throws {
        if let userData = child("udta", of: root) {
            let at = children(of: userData).last?.end ?? userData.bodyStart
            try splice(at..<at, with: atom, ancestors: [root, userData])
        } else {
            let at = children(of: nil).last?.end ?? root.bodyStart
            try splice(at..<at, with: Self.box("udta", atom).bytes, ancestors: [root])
        }
    }

    /// `item` added to iTunes' items, making `meta` and `ilst` where the file has none.
    private mutating func addItem(_ item: [UInt8]) throws {
        guard let userData = child("udta", of: root), let meta = child("meta", of: userData) else {
            try addToUserData(Self.newMeta(Self.box("ilst", item).bytes))
            return
        }
        if let list = child("ilst", of: meta) {
            let at = children(of: list).last?.end ?? list.bodyStart
            try splice(at..<at, with: item, ancestors: [root, userData, meta, list])
        } else {
            let at = children(of: meta).last?.end ?? meta.end
            try splice(
                at..<at,
                with: Self.box("ilst", item).bytes,
                ancestors: [root, userData, meta]
            )
        }
    }
}
