import Foundation

/// A PDF's dates (PLAN.md §M46 ▸ Slice 9), which are the same thing as a photo's: a clock as its writer
/// read it, and that clock's offset from UTC where the writer gave one.
///
/// CoreGraphics parses them too (`CGPDFStringCopyDate`), but answers a moment and drops the offset, so a
/// document written at 09:00 in Kyiv reads as 07:00 on a Mac in London with nothing to say where it was
/// written. Read here instead, the clock stays as written, and the zone is shown beside it as the Image
/// tab shows a photo's.
extension PhotoDate {
    /// A PDF date, ISO 32000-1 §7.9.4: `D:YYYYMMDDHHmmSSOHH'mm'`, where everything after the year may be
    /// left out and `O` is `+`, `-` or `Z`.
    ///
    /// The five shapes 124 PDFs on the development Mac wrote (probed 2026-12-18) all read: an offset as
    /// `+02'00'` or `-05'00'`, `Z` alone, `Z00'00'`, and none. So do the near misses the specification's
    /// own history invites: no `D:`, no closing apostrophe, `+0200`, `+02`, and an ISO 8601 date
    /// ("2023-01-23T12:18:24Z"), which Microsoft's labels write into a PDF's custom fields. A date with no
    /// hour is a date alone, where the specification would make it midnight, since a midnight nobody wrote
    /// reads as a time someone did.
    public init?(pdf text: String) {
        var rest = Substring(text).drop { $0.isWhitespace || $0 == "\0" }
        while let last = rest.last, last.isWhitespace || last == "\0" {
            rest = rest.dropLast()
        }
        if rest.hasPrefix("D:") { rest = rest.dropFirst(2) }
        if rest.count >= 10, rest.dropFirst(4).first == "-" {
            self.init(isoDate: rest)
            return
        }
        let digits = Array(rest.prefix { $0.isASCII && $0.isNumber })
        guard [4, 6, 8, 10, 12, 14].contains(digits.count) else { return nil }
        let field = { (start: Int) -> Int? in
            start + 2 <= digits.count ? Int(String(digits[start..<start + 2])) : nil
        }
        guard let year = Int(String(digits[0..<4])) else { return nil }
        self.init(
            year: year,
            month: field(4) ?? 1,
            day: field(6) ?? 1,
            hour: field(8),
            minute: field(8) == nil ? nil : field(10) ?? 0,
            second: field(8) == nil ? nil : field(12) ?? 0,
            utcOffset: Self.pdfOffset(rest.dropFirst(digits.count))
        )
    }

    /// "2023-01-23T12:18:24Z", "2023-01-23T12:18:24+02:00" or "2023-01-23".
    private init?(isoDate text: Substring) {
        let (clock, zone) = Self.splitZone(text)
        let numbers = clock.split { !($0.isASCII && $0.isNumber) }.compactMap { Int($0) }
        guard numbers.count == 3 || numbers.count >= 5 else { return nil }
        self.init(
            year: numbers[0], month: numbers[1], day: numbers[2],
            hour: numbers.count > 3 ? numbers[3] : nil,
            minute: numbers.count > 4 ? numbers[4] : nil,
            second: numbers.count > 3 ? (numbers.count > 5 ? numbers[5] : 0) : nil,
            utcOffset: zone.flatMap { Self.offset(String($0)) }
        )
    }

    /// The clock and its zone, "+02:00" or "Z", where the text ends in one after its time.
    private static func splitZone(_ text: Substring) -> (Substring, Substring?) {
        guard let time = text.firstIndex(of: "T") else { return (text, nil) }
        guard let sign = text[time...].firstIndex(where: { "+-Z".contains($0) }) else {
            return (text, nil)
        }
        return (text[..<sign], text[sign...])
    }

    /// Seconds east of UTC from what follows a PDF date's clock: `Z` with anything after it, or a sign
    /// with its hours and perhaps its minutes, each perhaps closed by an apostrophe. `nil` where there is
    /// nothing, which the specification calls a clock whose relation to UTC is unknown.
    private static func pdfOffset(_ text: Substring) -> Int? {
        guard let sign = text.first else { return nil }
        if sign == "Z" { return 0 }
        guard sign == "+" || sign == "-" else { return nil }
        let digits = text.dropFirst().filter { $0 != "'" && $0 != ":" && !$0.isWhitespace }
        guard digits.count == 2 || digits.count == 4, digits.allSatisfy(\.isASCII) else { return nil }
        let minutes = digits.count == 4 ? Int(digits.suffix(2)) : 0
        guard let hours = Int(digits.prefix(2)), let minutes, hours <= 18, minutes < 60 else {
            return nil
        }
        let seconds = hours * 3600 + minutes * 60
        return sign == "-" ? -seconds : seconds
    }
}
