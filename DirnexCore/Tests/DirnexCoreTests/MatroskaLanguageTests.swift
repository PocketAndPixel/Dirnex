import Foundation
import Testing

@testable import DirnexCore

/// A track's language in Matroska's two spellings (PLAN.md §M46 ▸ Slice 4): the BCP 47 tag and the
/// ISO 639-2 bibliographic code `Language` holds, which Foundation does not give.
@Suite("Matroska language")
struct MatroskaLanguageTests {
    @Test("A tag's Language code is the bibliographic one, and und where there is none")
    func legacyCodes() {
        #expect(MatroskaLanguage.legacyCode(for: "en") == "eng")
        #expect(MatroskaLanguage.legacyCode(for: "en-US") == "eng")
        #expect(MatroskaLanguage.legacyCode(for: "de-AT") == "ger")
        #expect(MatroskaLanguage.legacyCode(for: "fr-CA") == "fre")
        #expect(MatroskaLanguage.legacyCode(for: "zh-Hans") == "chi")
        #expect(MatroskaLanguage.legacyCode(for: "es-419") == "spa")
        #expect(MatroskaLanguage.legacyCode(for: "ru") == "rus")
        #expect(MatroskaLanguage.legacyCode(for: "fil") == "fil")
        #expect(
            MatroskaLanguage.legacyCode(for: "deu") == "ger",
            "a terminology code given as a tag"
        )
        #expect(MatroskaLanguage.legacyCode(for: "und") == "und")
        #expect(MatroskaLanguage.legacyCode(for: "") == "und")
    }

    @Test("A stored Language code reads as its tag, and a tag stays as it is")
    func tags() {
        #expect(MatroskaLanguage.tag(forStored: "ger") == "de")
        #expect(MatroskaLanguage.tag(forStored: "rus") == "ru")
        #expect(MatroskaLanguage.tag(forStored: "fre") == "fr")
        #expect(MatroskaLanguage.tag(forStored: "eng") == "en")
        #expect(
            MatroskaLanguage.tag(forStored: "fil") == "fil",
            "no two-letter code: three letters stay"
        )
        #expect(MatroskaLanguage.tag(forStored: "und") == "und")
        #expect(MatroskaLanguage.tag(forStored: "en-US") == "en-US")
        #expect(MatroskaLanguage.tag(forStored: "es-419") == "es-419")
    }

    @Test(
        "Each of the twenty languages with two codes: Foundation's tag goes to the bibliographic code and back"
    )
    func table() throws {
        #expect(MatroskaLanguage.bibliographicCodes.count == 20)
        for (terminology, bibliographic) in MatroskaLanguage.bibliographicCodes {
            let tag = try #require(
                Locale.Language(identifier: terminology).languageCode?.identifier(.alpha2),
                "\(terminology)"
            )
            #expect(
                Locale.Language(identifier: tag).languageCode?.identifier(.alpha3) == terminology,
                "\(tag)"
            )
            #expect(MatroskaLanguage.legacyCode(for: tag) == bibliographic, "\(tag)")
            #expect(MatroskaLanguage.tag(forStored: bibliographic) == tag, "\(bibliographic)")
        }
    }

    @Test("Language alone holds a bare language, and not a region or a script")
    func legacyCodeHolds() {
        #expect(MatroskaLanguage.legacyCodeHolds("de"))
        #expect(MatroskaLanguage.legacyCodeHolds("fil"))
        #expect(!MatroskaLanguage.legacyCodeHolds("fr-CA"))
        #expect(!MatroskaLanguage.legacyCodeHolds("zh-Hans"))
        #expect(!MatroskaLanguage.legacyCodeHolds("es-419"))
    }

    @Test("A tag is written in BCP 47's cases, and anything else is not a tag")
    func canonical() {
        #expect(MatroskaLanguage.canonicalTag("fr-ca") == "fr-CA")
        #expect(MatroskaLanguage.canonicalTag("ZH-hant-tw") == "zh-Hant-TW")
        #expect(MatroskaLanguage.canonicalTag("es-419") == "es-419")
        #expect(MatroskaLanguage.canonicalTag("und") == "und")
        #expect(MatroskaLanguage.canonicalTag("de-CH-1996") == "de-CH-1996")
        #expect(MatroskaLanguage.canonicalTag("en-x-AB-cd") == "en-x-ab-cd")
        #expect(MatroskaLanguage.canonicalTag("sr-Latn") == "sr-Latn")
        for bad in [
            "",
            "e",
            "fr_CA",
            "fr--CA",
            "-fr",
            "fr-",
            "français",
            "abcdefghi",
            "12",
            "en-abcdefghi",
            " en"
        ] {
            #expect(MatroskaLanguage.canonicalTag(bad) == nil, "\(bad)")
        }
    }
}
