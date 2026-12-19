import Foundation

/// A place typed or pasted into Get Info's Image tab (PLAN.md §M46 ▸ Slice 5), in the forms a map hands
/// out: decimal degrees with signs ("48.858222, 2.2945"), with hemispheres ("48.85822° N, 2.29450° E", as
/// Apple Maps copies it), or degrees, minutes and seconds ("48°51′29.6″N 2°17′40.2″E", as Google Maps
/// writes it, with straight quotes or curly ones).
public extension PhotoLocation {
    /// The place `text` names, latitude first unless its hemispheres say otherwise, or `nil` when it
    /// names none. A decimal comma is taken only between coordinates split by a semicolon, where it
    /// cannot be the separator.
    init?(coordinates text: String) {
        let parts = Self.halves(Self.normalized(text))
        guard parts.count == 2, let first = Coordinate(parts[0]), let second = Coordinate(parts[1])
        else { return nil }
        let (latitude, longitude) = first.axis == .longitude || second.axis == .latitude
            ? (second, first) : (first, second)
        guard latitude.axis != .longitude, longitude.axis != .latitude else { return nil }
        self.init(latitude: latitude.value, longitude: longitude.value)
    }

    /// The text the field starts from: decimal degrees to six places, a tenth of a metre, with a full
    /// stop in every language, since a comma separates the two.
    var coordinatesText: String {
        let style = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX"))
            .precision(.fractionLength(0...6))
            .grouping(.never)
        return "\(latitude.formatted(style)), \(longitude.formatted(style))"
    }

    /// The line a hemisphere letter puts a coordinate on.
    private enum Axis { case latitude, longitude }

    /// One coordinate: its value with its sign, and the axis its hemisphere letter names, if any.
    private struct Coordinate {
        let value: Double
        let axis: Axis?

        init?(_ text: Substring) {
            var text = text.trimmingCharacters(in: .whitespaces)
            var negative = false
            var axis: Axis?
            for letter in ["N", "S", "E", "W"] where text.hasPrefix(letter) || text.hasSuffix(letter) {
                guard axis == nil else { return nil }
                text = text.hasPrefix(letter) ? String(text.dropFirst()) : String(text.dropLast())
                axis = letter == "N" || letter == "S" ? .latitude : .longitude
                negative = letter == "S" || letter == "W"
            }
            text = text.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("-") {
                guard !negative else { return nil }
                negative = true
                text.removeFirst()
            } else if text.hasPrefix("+") {
                text.removeFirst()
            }
            // Degrees, then minutes and seconds where marked; nothing but marks and spaces between.
            let marks = "°'\" "
            let numbers = text.split { marks.contains($0) }
            guard (1...3).contains(numbers.count),
                  text.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." || marks.contains($0) })
            else { return nil }
            let values = numbers.compactMap { Double($0) }
            guard values.count == numbers.count, values.allSatisfy({ $0 >= 0 }),
                  values.dropFirst().allSatisfy({ $0 < 60 }),
                  numbers.dropLast().allSatisfy({ !$0.contains(".") })
            else { return nil }
            let degrees = values.enumerated().reduce(0) { sum, part in
                sum + part.element / pow(60, Double(part.offset))
            }
            value = negative ? -degrees : degrees
            self.axis = axis
        }
    }

    /// The text with every prime, quote and degree mark spelled one way, and letters in capitals. The
    /// commas, the semicolon and the space a Chinese or a Japanese keyboard types count as their own.
    private static func normalized(_ text: String) -> String {
        var text = text.uppercased()
        let marks = [
            ("′’‘`´", "'"),
            ("″”“", "\""),
            ("º˚", "°"),
            ("，、", ","),
            ("；", ";"),
            ("\u{3000}", " ")
        ]
        for (marks, plain) in marks {
            text = String(text.map { marks.contains($0) ? Character(plain) : $0 })
        }
        return text.replacingOccurrences(of: "''", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text split into its two coordinates: at a semicolon, at a comma, after a latitude's
    /// hemisphere, or at the one run of spaces between two plain numbers.
    private static func halves(_ text: String) -> [Substring] {
        if text.contains(";") {
            return text.replacingOccurrences(of: ",", with: ".").split(separator: ";")
        }
        if text.contains(",") {
            return text.split(separator: ",")
        }
        if let hemisphere = text.firstIndex(where: { $0 == "N" || $0 == "S" }),
           hemisphere != text.startIndex, hemisphere != text.index(before: text.endIndex) {
            let after = text.index(after: hemisphere)
            return [text[..<after], text[after...]]
        }
        return text.split(separator: " ")
    }
}
