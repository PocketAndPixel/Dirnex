import Foundation

/// What Get Info's PDF tab says of a document (PLAN.md §M46 ▸ Slice 9): its pages and their size, what
/// it says of itself, who made it and when, whether its pages hold text, and what its encryption allows.
///
/// **CoreGraphics reads the file and this reads CoreGraphics' answer** (`init(version:pages:…)`), as
/// `PhotoDetails` reads ImageIO's: the app opens the document with `CGPDFDocument` and hands over plain
/// values, and the tests hand over values made by hand, shaped as the 124 PDFs on the development Mac
/// answered on 2026-12-18. A third of those keep their objects in compressed streams and eight are
/// encrypted, so a reader of the core's own would have needed Flate, RC4 and AES for a few facts.
///
/// Numbers stay numbers, in points: the app words them in the user's language and units.
public struct PDFDetails: Equatable, Sendable {
    /// The version the document declares, its catalog's where that is later than its header's.
    public var version: Version?
    public var pageCount: Int
    /// The sizes the pages come in, as shown, the first page's first and the rest by how many pages
    /// have them. Empty where no page could be read: a document that needs a password to open.
    public var pageSizes: [PageSize]
    /// How many pages hold text, `nil` where the pages could not be read.
    public var pagesWithText: Int?
    public var protection: Protection

    public var title: String?
    public var author: String?
    public var subject: String?
    /// As the document writes them, one string: "invoice, 2026; supplier".
    public var keywords: String?
    /// The program the document was made in: "Microsoft® Word for Microsoft 365".
    public var creator: String?
    /// The program that wrote the PDF: "macOS Version 26.2 (Build 25C56) Quartz PDFContext".
    public var producer: String?
    public var created: PhotoDate?
    public var modified: PhotoDate?

    /// - Parameters:
    ///   - info: the document information dictionary's text entries, decoded, by key ("Title",
    ///     "CreationDate"). Empty for a document that needs a password, whose strings are still
    ///     encrypted and read as noise.
    public init(
        version: Version?,
        pageCount: Int,
        pages: [Page],
        info: [String: String],
        protection: Protection
    ) {
        self.version = version
        self.pageCount = pageCount
        self.protection = protection
        pageSizes = PageSize.tally(pages)
        pagesWithText = pages.isEmpty && pageCount > 0 ? nil : pages.count(where: \.hasText)
        let text = { (key: String) -> String? in
            let value = info[key]?.trimmingCharacters(in: .whitespacesAndNewlines.union(["\0"]))
            return value?.isEmpty == false ? value : nil
        }
        title = text("Title")
        author = text("Author")
        subject = text("Subject")
        keywords = text("Keywords")
        creator = text("Creator")
        producer = text("Producer")
        created = text("CreationDate").flatMap { PhotoDate(pdf: $0) }
        modified = text("ModDate").flatMap { PhotoDate(pdf: $0) }
    }

    /// The program that wrote the PDF, where it is not the one the document was made in: a page saved as
    /// a PDF by the app that drew it names one program twice.
    public var distinctProducer: String? {
        producer == creator ? nil : producer
    }

    /// A version as the header writes it, "1.7".
    public struct Version: Equatable, Sendable, CustomStringConvertible {
        public var major: Int
        public var minor: Int

        public init(major: Int, minor: Int) {
            self.major = major
            self.minor = minor
        }

        public var description: String {
            "\(major).\(minor)"
        }
    }

    /// One page as CoreGraphics reads it.
    public struct Page: Equatable, Sendable {
        /// The crop box's size in points, which is what a viewer shows, before the page is turned.
        public var width: Double
        public var height: Double
        /// The page's `/Rotate`, in degrees clockwise: a multiple of 90, perhaps negative or past 360.
        public var rotation: Int
        /// Whether the page's resources name a font, its forms' included: a page with none is a picture,
        /// a scan that was never read as text. The probe held this to PDFKit's `PDFPage.string`, and the
        /// two agreed on all 124 documents.
        public var hasText: Bool

        public init(width: Double, height: Double, rotation: Int = 0, hasText: Bool) {
            self.width = width
            self.height = height
            self.rotation = rotation
            self.hasText = hasText
        }

        /// Whether the page is turned a quarter or three, which swaps its sides on screen.
        var isTurned: Bool {
            ((rotation % 360) + 360) % 360 % 180 == 90
        }
    }
}

extension PDFDetails {
    /// A size the pages come in, as shown, with how many pages have it.
    public struct PageSize: Equatable, Sendable {
        /// Points, turned by the page's rotation.
        public var width: Double
        public var height: Double
        public var pageCount: Int

        public init(width: Double, height: Double, pageCount: Int) {
            self.width = width
            self.height = height
            self.pageCount = pageCount
        }

        /// The paper this is, either way up, or `nil` for a size of its own: a slide, a booklet.
        public var paper: PaperSize? {
            PaperSize.matching(width: width, height: height)
        }

        public var isLandscape: Bool {
            width > height
        }

        /// Millimetres, a point being 1/72 inch.
        public var millimetres: (width: Double, height: Double) {
            (width * 25.4 / 72, height * 25.4 / 72)
        }

        /// The pages' sizes, two sizes within a point of each other being one: a writer that rounds a
        /// page of A4 to 596 × 842 and one that keeps 595.28 × 841.89 made the same paper.
        static func tally(_ pages: [Page]) -> [PageSize] {
            var sizes: [PageSize] = []
            for page in pages {
                let (width, height) = page.isTurned
                    ? (page.height, page.width) : (page.width, page.height)
                if let index = sizes.firstIndex(where: {
                    abs($0.width - width) < 1 && abs($0.height - height) < 1
                }) {
                    sizes[index].pageCount += 1
                } else {
                    sizes.append(PageSize(width: width, height: height, pageCount: 1))
                }
            }
            guard let first = sizes.first else { return [] }
            return [first] + sizes.dropFirst().sorted { $0.pageCount > $1.pageCount }
        }
    }

    /// What a document's encryption allows.
    public enum Protection: Equatable, Sendable {
        /// Not encrypted.
        case none
        /// Encrypted, and opening without a password, with what the owner's password withholds: the eight
        /// documents on the development Mac that were encrypted were all of this kind.
        case restricted(withheld: Permissions)
        /// Encrypted with a password needed to open it, so nothing past the page count can be read.
        case passwordToOpen

        /// From CoreGraphics' answer: whether the document is encrypted, whether it opened, and the
        /// permissions it grants (`CGPDFAccessPermissions`, every bit set for a document that is not
        /// encrypted).
        public init(isEncrypted: Bool, isUnlocked: Bool, granted: UInt32) {
            if !isEncrypted {
                self = .none
            } else if !isUnlocked {
                self = .passwordToOpen
            } else {
                self = .restricted(
                    withheld: Permissions.all.subtracting(Permissions(rawValue: granted))
                )
            }
        }
    }

    /// The permissions a document's owner can withhold, by `CGPDFAccessPermissions`' bits, which the
    /// app's tests hold these to.
    public struct Permissions: OptionSet, Equatable, Sendable {
        public let rawValue: UInt32

        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        public static let lowQualityPrinting = Permissions(rawValue: 1 << 0)
        public static let highQualityPrinting = Permissions(rawValue: 1 << 1)
        public static let changes = Permissions(rawValue: 1 << 2)
        public static let assembly = Permissions(rawValue: 1 << 3)
        public static let copying = Permissions(rawValue: 1 << 4)
        public static let accessibility = Permissions(rawValue: 1 << 5)
        public static let commenting = Permissions(rawValue: 1 << 6)
        public static let formFilling = Permissions(rawValue: 1 << 7)

        public static let all: Permissions = [
            .lowQualityPrinting, .highQualityPrinting, .changes, .assembly, .copying,
            .accessibility, .commenting, .formFilling
        ]
    }
}
