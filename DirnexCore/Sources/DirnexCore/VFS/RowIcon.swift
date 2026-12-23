import Foundation
import UniformTypeIdentifiers

/// What the name column draws as a row's icon (2026-11-11), and a tile of the grid as its picture
/// (PLAN.md §M47). Decided from what the listing already knows, with no I/O; the app turns the answer
/// into an image.
///
/// Two measurements on this Mac (macOS 26) shaped it. A **file's** own icon is the same picture as
/// its type's: `NSWorkspace.icon(forFile:)` and `icon(for: UTType)` matched pixel for pixel on 47 of
/// 47 files in Downloads, so asking each file adds nothing, and what tells files apart is a picture
/// of the content, as Finder's list view draws. A **folder's** own icon is often not the generic one:
/// all 92 packages measured (applications, `.sparsebundle`, `.xcodeproj`) and Home's special folders
/// have their own, and the generic folder drawn for every one of them was simply wrong.
public enum RowIcon: Sendable, Hashable {
    /// The generic folder, for a folder that cannot be asked for its own icon.
    case folder
    /// The icon macOS draws for this type, one shared image per type.
    case type(UTType)
    /// The item's own icon, which only the item on disk can say: an application's, a bundle's, Home's
    /// special folders, a folder with a custom icon. Until it has loaded, a package is drawn with its
    /// type's icon and any other folder as ``folder``.
    case item(packageType: UTType?)
    /// A Quick Look picture of the content. Drawn as `.type(fallback)` until it arrives, and for good
    /// when Quick Look has none.
    case thumbnail(fallback: UTType)
    /// The Photos library's own small picture of a photo or a video, which PhotoKit keeps on this Mac
    /// beside the originals (PLAN.md §M47 Slice 7). Drawn as `.type(fallback)` until it arrives, and for
    /// good when the library has none here.
    case photo(fallback: UTType)
}

public extension RowIcon {
    /// The icon for `entry`.
    ///
    /// The item's own icon and a picture of its content both need the item itself, so both are only
    /// for an item on **this Mac's** storage and with its bytes here:
    /// - Not over a remote backend or inside an archive, where reading the item is a transfer or an
    ///   extraction.
    /// - Not on a mounted share (`MNT_LOCAL` clear). A thumbnail there is a network read, and a share
    ///   whose server has gone away would hold the request for as long as it is gone.
    /// - Not a dataless cloud item, which a read would download (HISTORY.md §M15 measured 1.1 s to
    ///   materialize 200 KB).
    ///
    /// The Photos library is the one place that has pictures of its own to give, without its originals
    /// being read or even here, so each of its files is asked for as a ``photo(fallback:)``.
    ///
    /// Anything else gets the type icon, as every row did before. A package keeps its type there too,
    /// so an application on a server is drawn as an application rather than as a folder.
    ///
    /// `mounts` is ``MountTable/current()``, read once by the caller for many rows. A path no mount
    /// contains means the table could not be read, and is treated as a share: unknown is not local.
    ///
    /// `pictureSide` is the side in points of the square a picture would be drawn in, which decides
    /// what is worth one (``isPreviewed(_:byteSize:pictureSide:)``), or `nil` for no pictures at all.
    static func of(
        _ entry: FileEntry,
        mounts: [MountTableEntry],
        pictureSide: CGFloat?
    ) -> RowIcon {
        let isHere = isOnThisMac(entry, mounts: mounts)
        switch entry.kind {
        case .directory:
            let package = packageType(of: entry.name)
            if isHere { return .item(packageType: package) }
            return package.map(RowIcon.type) ?? .folder
        case .symlink where entry.symlinkTargetKind == .directory:
            // Drawn and navigated as a folder (`isDirectoryLike`), and never followed for an icon.
            return .folder
        case .file:
            let type = fileType(of: entry.name)
            if pictureSide != nil, entry.path.backend.isPhotos { return .photo(fallback: type) }
            if let pictureSide, isHere,
               isPreviewed(type, byteSize: entry.byteSize, pictureSide: pictureSide) {
                return .thumbnail(fallback: type)
            }
            return .type(type)
        case .symlink, .other:
            return .type(fileType(of: entry.name))
        }
    }

    /// The side from which every file is asked for a picture. Smaller than this a page is a white
    /// square with grey lines; from here its lines can be told apart (looked at from 16 to 96 pt,
    /// 2026-12-22).
    public static let pageSide: CGFloat = 64

    /// The most bytes a web page or an XML file may have to be asked for a picture. Quick Look loads
    /// the whole of one before it draws the top: 0.6 s for 1 MB, 1.9 s for 4 MB, 11.7 s for 16 MB, and
    /// 36 s with 7 GB of memory for 305 MB (measured 2026-12-22). Plain text and JSON are read only as
    /// far as they are drawn, 20 to 60 ms at half a gigabyte and more.
    static let markupByteLimit: Int64 = 2 * 1024 * 1024

    /// Whether to ask Quick Look for a picture of a file of this type, drawn in a square of
    /// `pictureSide` points.
    ///
    /// Images, video and PDFs at any size. Everything else from ``pageSide`` up, where Quick Look
    /// decides: it draws text, a README with no type, sound's covers, documents and fonts, and answers
    /// in a millisecond or two when it has nothing. In a row it is not asked, though Finder draws those
    /// too. At 16 pt a page of text is a white square with grey lines (seen 2026-11-11 for `.js`,
    /// `.json`, `.txt` and `.md` alike), which says less than the type icon it would replace, and
    /// sound without a cover is a note on a blank page.
    ///
    /// A `.ts` file is a movie here, because macOS says so, and nearly every one is TypeScript. It is
    /// asked all the same: a recording gets its picture, and the source file costs 5 ms to be told no.
    static func isPreviewed(_ type: UTType, byteSize: Int64, pictureSide: CGFloat) -> Bool {
        if type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .pdf) {
            return true
        }
        guard pictureSide >= pageSide else { return false }
        let isMarkup = type.conforms(to: .html) || type.conforms(to: .xml)
            || type.conforms(to: .webArchive)
        return !isMarkup || byteSize <= markupByteLimit
    }

    /// Whether a file of this name, for which Quick Look had nothing, is worth asking about once more
    /// as plain text.
    ///
    /// macOS draws no picture of `.css`, `.yml`, `.toml` or `.ini`, of a language it has no type for
    /// (Go, Rust, Kotlin), or of a TypeScript file, which it takes for a video. Told that the same file
    /// is plain text, it draws it (probed 2026-12-22). It then draws anything, a program included, so
    /// the caller looks at the bytes first (``TextPreview/read(contentsOf:byteLimit:)``).
    static func mayBeDrawnAsText(_ name: String, pictureSide: CGFloat) -> Bool {
        let type = fileType(of: name)
        guard pictureSide >= pageSide, !type.conforms(to: .image) else { return false }
        return type.conforms(to: .text) || SyntaxLanguage.forFile(named: name) != nil
    }

    /// The size in points to draw a picture of `pixels`, asked for at `pictureSide` points and
    /// `scale`, or `nil` when the type icon says more.
    ///
    /// Quick Look never enlarges: a picture whose original is smaller than what was asked comes back
    /// at the original's own pixels. Such a one is drawn a pixel to a point, as the image itself opens,
    /// and no larger than the square. Drawn at the screen's scale it would be half that size on a
    /// Retina display, which is how the list drew a 16-pixel icon at 8 points until 2026-12-22.
    ///
    /// One that came larger than asked is drawn as large as the square. PhotoKit's smallest picture is
    /// 64 pixels, whatever was asked for, which is twice a row's icon (measured 2026-12-23).
    ///
    /// An image is drawn however small it is, since that is what it looks like. Anything else, a
    /// song's cover above all, keeps its type icon when its picture would not fill half the square.
    static func pictureSize(
        pixels: CGSize,
        ofFileNamed name: String,
        pictureSide: CGFloat,
        scale: CGFloat
    ) -> CGSize? {
        let longest = max(pixels.width, pixels.height)
        guard longest > 0, scale > 0 else { return nil }
        let side = min(longest, pictureSide)
        guard side >= pictureSide / 2 || fileType(of: name).conforms(to: .image) else { return nil }
        let asked = pictureSide * scale
        // At the size asked for, or a pixel off it by rounding, this is the screen's own scale.
        let isAsAsked = abs(longest - asked) <= 1
        let ratio = isAsAsked ? 1 / scale : side / longest
        return CGSize(width: pixels.width * ratio, height: pixels.height * ratio)
    }

    /// The size in points to draw a picture at in a square of `pictureSide` while the one asked for
    /// there is loading, or `nil` to draw the type icon meanwhile. The picture in hand is `pixels`
    /// large and was asked for at `askedSide`.
    ///
    /// One that came as large as it was asked for fills the new square, as it filled its own. One that
    /// came smaller is the whole of its original, so it is drawn a pixel to a point, as the loaded one
    /// will be.
    ///
    /// `nil` when the pixels in hand are too few for a picture of this size. The file itself may have
    /// no more, and then there is no picture to come and nothing would take this one away.
    static func standInSize(
        pixels: CGSize,
        askedSide: CGFloat,
        ofFileNamed name: String,
        pictureSide: CGFloat,
        scale: CGFloat
    ) -> CGSize? {
        guard pictureSize(
            pixels: pixels, ofFileNamed: name, pictureSide: pictureSide, scale: scale
        ) != nil else { return nil }
        let longest = max(pixels.width, pixels.height)
        let isWhole = longest < askedSide * scale - 1
        let ratio = (isWhole ? min(longest, pictureSide) : pictureSide) / longest
        return CGSize(width: pixels.width * ratio, height: pixels.height * ratio)
    }

    /// The type a file of this name is, by its extension. Lowercased, as the icon cache has always
    /// keyed it; `.data` for a name with no extension.
    static func fileType(of name: String) -> UTType {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return .data }
        return UTType(filenameExtension: ext) ?? .data
    }

    /// The package type a folder of this name is, or `nil` for a plain folder. Looked up with
    /// `.directory` as the supertype, for the reason ``RenameSelection`` records: with the default
    /// `.data`, `app` comes back as the flat-file `com.apple.application-file`.
    static func packageType(of name: String) -> UTType? {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty,
              let type = UTType(filenameExtension: ext, conformingTo: .directory),
              type.conforms(to: .package) else { return nil }
        return type
    }

    private static func isOnThisMac(_ entry: FileEntry, mounts: [MountTableEntry]) -> Bool {
        guard entry.path.backend == .local, !entry.isDataless else { return false }
        return MountTable.entry(containing: entry.path.path, in: mounts)?.isLocal ?? false
    }
}
