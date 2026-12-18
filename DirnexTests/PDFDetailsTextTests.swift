import CoreGraphics
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// The words Get Info's PDF tab says a document in (PLAN.md §M46 ▸ Slice 9), and the permission bits the
/// core keeps held to CoreGraphics' own.
@Suite("Get Info ▸ the PDF tab's words")
struct PDFDetailsTextTests {
    private var readsEnglish: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
    }

    private func details(
        pages: [PDFDetails.Page],
        pageCount: Int? = nil,
        info: [String: String] = [:],
        protection: PDFDetails.Protection = .none
    ) -> PDFDetails {
        PDFDetails(
            version: PDFDetails.Version(major: 1, minor: 7),
            pageCount: pageCount ?? pages.count,
            pages: pages,
            info: info,
            protection: protection
        )
    }

    /// 8.5 as the region writes it: "8,5" in most of Europe.
    private let half = 8.5.formatted(.number.precision(.fractionLength(0...2)))

    private let a4 = PDFDetails.Page(width: 595.28, height: 841.89, hasText: true)
    private let letter = PDFDetails.Page(width: 612, height: 792, hasText: false)

    @Test("the core's permission bits are CoreGraphics' own")
    func permissionBits() {
        let pairs: [(PDFDetails.Permissions, CGPDFAccessPermissions)] = [
            (.lowQualityPrinting, .allowsLowQualityPrinting),
            (.highQualityPrinting, .allowsHighQualityPrinting),
            (.changes, .allowsDocumentChanges),
            (.assembly, .allowsDocumentAssembly),
            (.copying, .allowsContentCopying),
            (.accessibility, .allowsContentAccessibility),
            (.commenting, .allowsCommenting),
            (.formFilling, .allowsFormFieldEntry)
        ]
        for (ours, theirs) in pairs {
            #expect(ours.rawValue == theirs.rawValue)
        }
    }

    @Test(
        "a paper is said in its own units, whatever the region, and a size of its own in the region's"
    )
    func pageSizes() {
        let sizes = details(pages: [a4]).pageSizes
        #expect(PDFDetailsText.pageSize(sizes[0]).hasPrefix("A4 · 210 × 297"))
        let turned = details(
            pages: [PDFDetails.Page(width: 595.28, height: 841.89, rotation: 90, hasText: false)]
        )
        let landscape = PDFDetailsText.pageSize(turned.pageSizes[0])
        #expect(landscape.hasPrefix(String(
            localized: "\("A4") landscape",
            comment: "Get Info's PDF tab: a paper turned on its side; %@ is its name, \"A4\" or \"US Letter\"."
        )))
        #expect(landscape.contains("297 × 210"))

        let own = details(pages: [PDFDetails.Page(width: 400, height: 400, hasText: false)]).pageSizes[
            0
        ]
        let millimetres = Measurement(value: 0, unit: UnitLength.millimeters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided))
            .trimmingCharacters(in: .decimalDigits.union(.whitespaces))
        #expect(
            PDFDetailsText.measurement(own).hasSuffix(millimetres) == (
                Locale.current.measurementSystem != .us
            )
        )
        #expect(own.paper == nil && !PDFDetailsText.pageSize(own).contains("·"))

        if readsEnglish {
            #expect(PDFDetailsText.pageSize(sizes[0]) == "A4 · 210 × 297 mm")
            let us = details(pages: [letter]).pageSizes[0]
            #expect(PDFDetailsText.pageSize(us) == "US Letter · \(half) × 11 in")
            #expect(landscape == "A4 landscape · 297 × 210 mm")
        }
    }

    @Test("several sizes: the first page's, how many others, and every one in the tooltip")
    func severalSizes() throws {
        let sizes = details(pages: [a4, letter, a4]).pageSizes
        let row = try #require(PDFDetailsText.pageSizes(sizes))
        #expect(row.hasPrefix(PDFDetailsText.pageSize(sizes[0])))
        let breakdown = try #require(PDFDetailsText.pageSizeBreakdown(sizes))
        #expect(breakdown.components(separatedBy: "\n").count == 2)
        #expect(PDFDetailsText.pageSizeBreakdown(details(pages: [a4]).pageSizes) == nil)
        if readsEnglish {
            #expect(row == "A4 · 210 × 297 mm and 1 other size")
            #expect(breakdown == "A4 · 210 × 297 mm: 2 pages\nUS Letter · \(half) × 11 in: 1 page")
        }
    }

    @Test("text on every page, on some, on none, or nothing said when the pages could not be read")
    func text() {
        let every = PDFDetailsText.text(details(pages: [a4, a4]))
        let some = PDFDetailsText.text(details(pages: [a4, letter, letter]))
        let none = PDFDetailsText.text(details(pages: [letter]))
        #expect(Set([every, some, none]).count == 3)
        #expect(some == String(
            localized: "On \(1) of \(3) pages",
            comment: """
            Get Info's PDF tab, the Text row: %1$lld pages hold text, of %2$lld in the document. Plural \
            on the second.
            """
        ))
        #expect(
            PDFDetailsText.text(details(pages: [], pageCount: 4, protection: .passwordToOpen)) == nil
        )
        if readsEnglish {
            #expect(every == "On every page")
            #expect(some == "On 1 of 3 pages")
            #expect(none == "None: the pages are pictures")
        }
    }

    @Test(
        "what encryption withholds, printing first, and high quality only when low quality is allowed"
    )
    func protection() {
        #expect(PDFDetailsText.protection(.none) == nil)
        let all = PDFDetailsText.withheldWords([.copying, .lowQualityPrinting, .highQualityPrinting])
        let high = PDFDetailsText.withheldWords([.highQualityPrinting])
        #expect(all.count == 2 && high.count == 1 && all[0] != high[0])
        #expect(PDFDetailsText.withheldWords([]).isEmpty)
        #expect(PDFDetailsText.withheldWords(.all).count == 7, "printing once, and six more")
        if readsEnglish {
            #expect(PDFDetailsText.protection(.passwordToOpen) == "Needs a password to open")
            #expect(
                PDFDetailsText.protection(.restricted(withheld: [])) == "Encrypted, with no restrictions"
            )
            #expect(
                PDFDetailsText.protection(
                    .restricted(withheld: [.changes, .copying, .lowQualityPrinting])
                )
                    == "Not allowed: " + ["printing", "copying", "changes"].formatted(
                        .list(type: .and)
                    )
            )
            #expect(high == ["high-quality printing"])
        }
    }

    @Test("a date with its offset is said in this Mac's zone; one without, as written")
    func dates() throws {
        let utc = try #require(PhotoDate(pdf: "D:20240102030405Z"))
        #expect(PDFDetailsText.date(utc) == Date(timeIntervalSince1970: 1_704_164_645).formatted(
            date: .abbreviated, time: .standard
        ))
        let kyiv = try #require(PhotoDate(pdf: "D:20240102050405+02'00'"))
        #expect(PDFDetailsText.date(kyiv) == PDFDetailsText.date(utc), "one moment, one text")
        let floating = try #require(PhotoDate(pdf: "D:20240102030405"))
        #expect(PDFDetailsText.date(floating) == PhotoDetailsText.date(floating))
        let day = try #require(PhotoDate(pdf: "D:20240102"))
        #expect(PDFDetailsText.date(day) == PhotoDetailsText.date(day))
    }

    @Test(
        "a group with nothing in it is left out, and the producer only where it is another program"
    )
    func sections() {
        let bare = details(pages: [a4])
        #expect(
            PDFDetailsText.sections(bare).count == 1,
            "no words and no provenance, only the pages"
        )
        let full = details(pages: [a4], info: [
            "Title": "Harbour Report", "Creator": "Pages", "Producer": "Quartz PDFContext",
            "CreationDate": "D:20240102030405Z"
        ])
        let sections = PDFDetailsText.sections(full)
        #expect(sections.count == 3)
        #expect(sections[0].map(\.value) == ["Harbour Report"])
        #expect(sections[2].map(\.value).suffix(2) == ["Pages", "Quartz PDFContext"])
        let same = details(pages: [a4], info: ["Creator": "Pages", "Producer": "Pages"])
        #expect(PDFDetailsText.provenance(same).map(\.value) == ["Pages"])
        #expect(PDFDetailsText.document(full).contains(PDFDetailsText.Field(
            label: PDFDetailsText.versionLabel, value: "1.7"
        )))
    }
}
