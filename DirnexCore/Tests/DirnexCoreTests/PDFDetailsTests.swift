import Foundation
import Testing

@testable import DirnexCore

/// Get Info's PDF details as the core reads them (PLAN.md §M46 ▸ Slice 9), from values made by hand in
/// the shapes CoreGraphics gave for the 124 PDFs on the development Mac on 2026-12-18. The names and
/// titles are made up. The app's tests hold the permission bits to `CGPDFAccessPermissions` and read
/// PDFs CoreGraphics wrote.
@Suite("PDF details")
struct PDFDetailsTests {
    // MARK: - Dates

    @Test("the five shapes 124 PDFs wrote: an offset either way, Z alone, Z with zeros, and none")
    func dateShapes() throws {
        let east = try #require(PhotoDate(pdf: "D:20231015123045+02'00'"))
        #expect([east.year, east.month, east.day] == [2023, 10, 15] as [Int])
        #expect(east.hour == 12 && east.minute == 30 && east.second == 45)
        #expect(east.utcOffset == 7200)
        #expect(east.date == Date(timeIntervalSince1970: 1_697_365_845), "10:30:45 UTC")
        #expect(PhotoDate(pdf: "D:20231015123045-05'30'")?.utcOffset == -(5 * 3600 + 30 * 60))
        #expect(PhotoDate(pdf: "D:20231015123045Z")?.utcOffset == 0)
        #expect(PhotoDate(pdf: "D:20231015123045Z00'00'")?.utcOffset == 0)
        let unknown = try #require(PhotoDate(pdf: "D:20231015123045"))
        #expect(
            unknown.utcOffset == nil && unknown.hour == 12,
            "a clock with no zone, kept as written"
        )
    }

    @Test("the near misses: no D:, no closing apostrophe, +0200, +02, padding, and ISO 8601")
    func dateNearMisses() {
        #expect(PhotoDate(pdf: "20231015123045+02'00'")?.utcOffset == 7200)
        #expect(PhotoDate(pdf: "D:20231015123045+02'00")?.utcOffset == 7200)
        #expect(PhotoDate(pdf: "D:20231015123045+0200")?.utcOffset == 7200)
        #expect(PhotoDate(pdf: "D:20231015123045+02")?.utcOffset == 7200)
        #expect(PhotoDate(pdf: " D:20231015123045Z\0")?.utcOffset == 0)
        let iso = PhotoDate(pdf: "2023-01-23T12:18:24Z")
        #expect(iso?.day == 23 && iso?.hour == 12 && iso?.second == 24 && iso?.utcOffset == 0)
        #expect(PhotoDate(pdf: "2023-01-23T12:18:24+02:00")?.utcOffset == 7200)
        #expect(PhotoDate(pdf: "2023-01-23T12:18")?.second == 0)
        #expect(PhotoDate(pdf: "2023-01-23")?.hour == nil)
    }

    @Test("a date with no hour is a date alone, and the parts left out are the first of their kind")
    func datePartial() {
        let day = PhotoDate(pdf: "D:20231015")
        #expect(day?.day == 15 && day?.hour == nil && day?.minute == nil)
        let year = PhotoDate(pdf: "D:2023")
        #expect(year?.month == 1 && year?.day == 1 && year?.hour == nil)
        let minute = PhotoDate(pdf: "D:202310151230")
        #expect(minute?.minute == 30 && minute?.second == 0)
    }

    @Test(
        "not dates: a writer's year 0, a 30 February, an odd count of digits, and an offset of 25 hours"
    )
    func dateRefusals() {
        #expect(PhotoDate(pdf: "D:00000101000000Z") == nil, "seen once in the corpus")
        #expect(PhotoDate(pdf: "D:20230230120000") == nil)
        #expect(PhotoDate(pdf: "D:2023101512304") == nil)
        #expect(PhotoDate(pdf: "") == nil && PhotoDate(pdf: "yesterday") == nil)
        #expect(PhotoDate(pdf: "D:20231015123045+25'00'")?.utcOffset == nil)
    }

    // MARK: - The document

    @Test(
        "the information dictionary: trimmed, empties left out, and the dates read with their offsets"
    )
    func information() throws {
        let details = PDFDetails(
            version: .init(major: 1, minor: 7),
            pageCount: 2,
            pages: [a4(text: true), a4(text: true)],
            info: [
                "Title": "  Quarterly figures\0", "Author": "", "Subject": " ",
                "Keywords": "invoice, 2026; supplier",
                "Creator": "Microsoft® Word for Microsoft 365",
                "Producer": "Microsoft® Word for Microsoft 365",
                "CreationDate": "D:20260301091500+02'00'", "ModDate": "D:20260302101500Z",
                "MSIP_Label_SetDate": "2023-01-23T12:18:24Z"
            ],
            protection: .none
        )
        #expect(details.version?.description == "1.7")
        #expect(details.title == "Quarterly figures")
        #expect(
            details.author == nil && details.subject == nil,
            "24 titles and 14 authors were empty"
        )
        #expect(details.keywords == "invoice, 2026; supplier")
        #expect(details.creator == "Microsoft® Word for Microsoft 365")
        #expect(details.distinctProducer == nil, "one program named twice")
        #expect(details.created?.utcOffset == 7200 && details.created?.hour == 9)
        #expect(details.modified?.utcOffset == 0)
    }

    @Test("a producer other than the program it was made in is its own row")
    func producer() {
        let details = PDFDetails(
            version: nil, pageCount: 0, pages: [],
            info: ["Creator": "Pages", "Producer": "macOS Version 26.2 Quartz PDFContext"],
            protection: .none
        )
        #expect(details.distinctProducer == "macOS Version 26.2 Quartz PDFContext")
        #expect(details.pagesWithText == 0 && details.pageSizes.isEmpty, "a document of no pages")
    }

    @Test(
        "the pages' sizes as shown: turned by their rotation, rounding merged, the first page's first"
    )
    func pageSizes() {
        let pages = [
            PDFDetails.Page(width: 612, height: 792, hasText: true),
            a4(text: true),
            PDFDetails.Page(width: 596, height: 842, hasText: true),
            PDFDetails.Page(width: 595.28, height: 841.89, rotation: 360, hasText: false),
            PDFDetails.Page(width: 595.28, height: 841.89, rotation: 90, hasText: false),
            PDFDetails.Page(width: 595.28, height: 841.89, rotation: -270, hasText: false),
            PDFDetails.Page(width: 841.89, height: 595.28, rotation: 450, hasText: false)
        ]
        let details = PDFDetails(
            version: nil, pageCount: pages.count, pages: pages, info: [:], protection: .none
        )
        let sizes = details.pageSizes
        #expect(sizes.count == 3)
        #expect(sizes.map(\.pageCount) == [1, 4, 2], "Letter first, then A4 upright, then A4 turned")
        #expect(sizes[0].paper == .letter && !sizes[0].isLandscape)
        #expect(sizes[1].paper == .a4 && !sizes[1].isLandscape)
        #expect(sizes[2].paper == .a4 && sizes[2].isLandscape, "a quarter turn, either way")
        #expect(details.pagesWithText == 3)
    }

    @Test("a document that needs a password: its pages counted, their sizes and text unknown")
    func locked() {
        let details = PDFDetails(
            version: .init(major: 1, minor: 4), pageCount: 3, pages: [], info: [:],
            protection: PDFDetails.Protection(isEncrypted: true, isUnlocked: false, granted: 0)
        )
        #expect(details.protection == .passwordToOpen)
        #expect(details.pageCount == 3 && details.pagesWithText == nil && details.pageSizes.isEmpty)
    }

    @Test("what the encryption withholds, from CoreGraphics' grants")
    func protection() {
        #expect(PDFDetails.Protection(isEncrypted: false, isUnlocked: true, granted: .max) == .none)
        // Seen: 3 (printing alone), 35 (and accessibility), 140 (forms, assembly, changes) and 32.
        let printing = PDFDetails.Protection(isEncrypted: true, isUnlocked: true, granted: 3)
        #expect(printing == .restricted(withheld: [
            .changes, .assembly, .copying, .accessibility, .commenting, .formFilling
        ]))
        let forms = PDFDetails.Protection(isEncrypted: true, isUnlocked: true, granted: 140)
        guard case let .restricted(withheld) = forms else {
            Issue.record("an encrypted document that opened")
            return
        }
        #expect(withheld.contains(.copying) && withheld.contains(.lowQualityPrinting))
        #expect(!withheld.contains(.formFilling) && !withheld.contains(.changes))
        let open = PDFDetails.Protection(isEncrypted: true, isUnlocked: true, granted: .max)
        #expect(open == .restricted(withheld: []), "encrypted, withholding nothing")
    }

    // MARK: - Paper

    @Test("papers either way up, within two points, and sizes of their own named none")
    func paper() {
        #expect(PaperSize.matching(width: 595, height: 842) == .a4)
        #expect(PaperSize.matching(width: 842, height: 595) == .a4)
        #expect(PaperSize.matching(width: 596, height: 842) == .a4)
        #expect(PaperSize.matching(width: 612, height: 792) == .letter)
        #expect(PaperSize.matching(width: 1008, height: 612) == .legal)
        #expect(PaperSize.matching(width: 841.89, height: 1190.55) == .a3)
        #expect(PaperSize.matching(width: 794, height: 595) == nil, "seen: 280 × 210 mm")
        #expect(PaperSize.matching(width: 792, height: 595) == nil, "Letter's width, A4's height")
        #expect(PaperSize.matching(width: 1920, height: 1080) == nil)
        let a4 = PDFDetails.PageSize(width: 595.28, height: 841.89, pageCount: 1).millimetres
        #expect(abs(a4.width - 210) < 0.01 && abs(a4.height - 297) < 0.01)
        #expect(PaperSize.a4.isMetric && !PaperSize.letter.isMetric)
    }

    private func a4(text: Bool) -> PDFDetails.Page {
        PDFDetails.Page(width: 595.28, height: 841.89, hasText: text)
    }
}
