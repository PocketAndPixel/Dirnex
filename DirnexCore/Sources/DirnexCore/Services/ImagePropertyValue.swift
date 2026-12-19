import Foundation

/// How `PhotoDetails` reads one value of ImageIO's property dictionary, whatever type it came in.
///
/// ImageIO answers with `CFNumber`, `CFString` and `CFArray`, and a hand-made dictionary in a test with
/// Swift's `Int`, `Double` and `String`; both bridge through `NSNumber` and `String`. A number also
/// comes as text now and then, and a list where one value is meant (`ISOSpeedRatings`), so each reader
/// takes all three.
enum ImagePropertyValue {
    /// The text, trimmed of spaces and of the NULs a camera pads its fields with, or `nil` when nothing
    /// is left. The 2026-12-16 corpus had a Nikon's software as "Ver.1.01 " and 1 267 `UserComment`s of
    /// NULs alone.
    static func text(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: Self.padding)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A list of texts, each trimmed, the empty ones left out; a single text is a list of one.
    static func texts(_ value: Any?) -> [String] {
        if let list = value as? [Any] { return list.compactMap(text) }
        return text(value).map { [$0] } ?? []
    }

    /// The number, from a number, a text that is one, or the first of a list. Never a Boolean, and never
    /// one that is not finite.
    static func number(_ value: Any?) -> Double? {
        let number: Double? = switch value {
        case let list as [Any]: list.first.flatMap { self.number($0) }
        case let string as String: Double(string.trimmingCharacters(in: Self.padding))
        case let number as NSNumber where !isBoolean(number): number.doubleValue
        default: nil
        }
        guard let number, number.isFinite else { return nil }
        return number
    }

    /// The number when it is a whole one that fits an `Int`.
    static func integer(_ value: Any?) -> Int? {
        guard let number = number(value), number == number.rounded(),
              abs(number) < Double(Int32.max) else { return nil }
        return Int(number)
    }

    /// The number when it is above zero: a size, an exposure or a focal length of 0 is a field a camera
    /// left blank.
    static func positiveNumber(_ value: Any?) -> Double? {
        number(value).flatMap { $0 > 0 ? $0 : nil }
    }

    /// The whole number when it is above zero.
    static func positiveInteger(_ value: Any?) -> Int? {
        integer(value).flatMap { $0 > 0 ? $0 : nil }
    }

    /// A Boolean, from `CFBoolean` or a number.
    static func flag(_ value: Any?) -> Bool? {
        switch value {
        case let flag as Bool: flag
        case let number as NSNumber: number.boolValue
        default: nil
        }
    }

    /// The dictionary inside, or an empty one.
    static func dictionary(_ value: Any?) -> [String: Any] {
        value as? [String: Any] ?? [:]
    }

    private static let padding = CharacterSet.whitespacesAndNewlines.union(
        CharacterSet(charactersIn: "\0")
    )

    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}
