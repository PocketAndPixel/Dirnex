import Foundation

/// A Matroska track's language in its two spellings (PLAN.md §M46 ▸ Slice 4): `LanguageBCP47`, a BCP 47
/// tag ("ru", "fr-CA", "es-419"), and the older `Language`, an ISO 639-2 code ("rus", "fre"), which a
/// file's `LanguageBCP47` overrides where it has both.
///
/// Probed 2026-12-16 over 542 files: mkvmerge from version 51 writes both, leaving `Language` out for
/// English (its default), and older muxers write `Language` alone. `Language` holds the **bibliographic**
/// code ("ger", "fre", "chi", "cze", "rum", "dut", "gre", "ice", "slo" were all met), while Foundation
/// gives the terminology one ("deu"), so the twenty languages where the two differ are listed here.
public enum MatroskaLanguage {
    /// The ISO 639-2 terminology codes whose bibliographic code differs, mapped to it. The whole list:
    /// ISO 639-2 gives a second code to these twenty languages and no others.
    static let bibliographicCodes: [String: String] = [
        "sqi": "alb", "hye": "arm", "eus": "baq", "mya": "bur", "zho": "chi",
        "ces": "cze", "nld": "dut", "fra": "fre", "kat": "geo", "deu": "ger",
        "ell": "gre", "isl": "ice", "mkd": "mac", "mri": "mao", "msa": "may",
        "fas": "per", "ron": "rum", "slk": "slo", "bod": "tib", "cym": "wel"
    ]

    /// The bibliographic codes mapped back to the terminology ones Foundation knows.
    static let terminologyCodes = Dictionary(
        uniqueKeysWithValues: bibliographicCodes.map { ($0.value, $0.key) }
    )

    /// The `Language` code for `tag`: "de-AT" gives "ger", "en" gives "eng", and a tag with no
    /// three-letter code gives "und", the code for a language the file does not name.
    public static func legacyCode(for tag: String) -> String {
        let subtag = tag.split(separator: "-").first.map(String.init)?.lowercased() ?? ""
        guard !subtag.isEmpty else { return "und" }
        let terminology: String? = if subtag.count == 3 {
            terminologyCodes[subtag] ?? subtag
        } else {
            Locale.Language(identifier: subtag).languageCode?.identifier(.alpha3)
        }
        guard let terminology, terminology.count == 3 else { return "und" }
        return bibliographicCodes[terminology] ?? terminology
    }

    /// The BCP 47 tag for a language as `MatroskaTrack.language` holds it: a `Language` code becomes a
    /// tag ("ger" gives "de", "rus" gives "ru"), and a tag is kept as it is. A three-letter code with no
    /// two-letter one stays three letters, which BCP 47 allows.
    public static func tag(forStored language: String) -> String {
        let lowered = language.lowercased()
        guard lowered.count == 3, !lowered.contains("-") else { return language }
        let terminology = terminologyCodes[lowered] ?? lowered
        return Locale.Language(identifier: terminology).languageCode?.identifier(.alpha2) ?? lowered
    }

    /// `tag` as BCP 47 writes it, the language in small letters, a two-letter region in capitals and a
    /// four-letter script with one ("fr-ca" gives "fr-CA", "zh-hant-tw" gives "zh-Hant-TW"), or `nil`
    /// when it is not a tag. A tag here is subtags of one to eight ASCII letters and digits joined by
    /// hyphens, the first of two to eight letters; past a one-letter subtag ("x", "u") the rest are
    /// an extension's and stay in small letters. Get Info's Language field is checked by it.
    public static func canonicalTag(_ tag: String) -> String? {
        let subtags = tag.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        let isAlphanumeric = { (text: String) in
            !text.isEmpty && text.count <= 8 && text.allSatisfy { $0.isASCII && (
                $0.isLetter || $0.isNumber
            ) }
        }
        guard let first = subtags.first, (2...8).contains(first.count),
              first.allSatisfy({ $0.isASCII && $0.isLetter }),
              subtags.allSatisfy(isAlphanumeric)
        else { return nil }
        var extended = false
        return subtags.enumerated().map { index, subtag in
            if index == 0 || extended { return subtag.lowercased() }
            if subtag.count == 1 {
                extended = true
                return subtag.lowercased()
            }
            let letters = subtag.allSatisfy(\.isLetter)
            if letters, subtag.count == 2 { return subtag.uppercased() }
            if letters, subtag.count == 4 { return subtag.prefix(1).uppercased() + subtag.dropFirst().lowercased(
            ) }
            return subtag.lowercased()
        }.joined(separator: "-")
    }

    /// Whether `Language` alone says all of `tag`: a tag with a region or a script ("fr-CA") does not.
    static func legacyCodeHolds(_ tag: String) -> Bool {
        tag.lowercased() == self.tag(forStored: legacyCode(for: tag)).lowercased()
    }
}
