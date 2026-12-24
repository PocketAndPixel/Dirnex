import Foundation
import Testing
import UniformTypeIdentifiers

@testable import DirnexCore

/// Which icon a row gets (``RowIcon/of(_:mounts:pictureSide:)``): the item's own and a picture of
/// the content only for an item on this Mac's storage with its bytes here, the type icon otherwise.
@Suite("Row icon")
struct RowIconTests {
    /// The boot disk, a share, and a local drive whose name starts like the share's, so a prefix match
    /// that ignored component boundaries would put it on the network.
    private static let mounts = [
        MountTableEntry(mountPoint: "/", isLocal: true),
        MountTableEntry(mountPoint: "/Volumes/NAS", isLocal: false),
        MountTableEntry(mountPoint: "/Volumes/NASBackup", isLocal: true)
    ]

    private static func entry(
        _ path: String,
        kind: FileEntry.Kind = .file,
        target: FileEntry.Kind? = nil,
        dataless: Bool = false,
        backend: VFSBackendID = .local,
        bytes: Int64 = 1
    ) -> FileEntry {
        FileEntry(
            path: VFSPath(backend: backend, path: path),
            name: (path as NSString).lastPathComponent,
            kind: kind,
            byteSize: bytes,
            modificationDate: Date(timeIntervalSince1970: 0),
            creationDate: Date(timeIntervalSince1970: 0),
            isHidden: false,
            permissions: 0o644,
            inode: 0,
            symlinkTargetKind: target,
            isDataless: dataless
        )
    }

    /// The icon at a row's size, or at `side` points.
    private static func icon(_ entry: FileEntry, previews: Bool = true, side: CGFloat = 16) -> RowIcon {
        RowIcon.of(entry, mounts: mounts, pictureSide: previews ? side : nil)
    }

    private static let sftp = VFSBackendID("sftp://probe@example.com:22")

    // MARK: - Folders

    @Test("a folder on this Mac is asked for its own icon, a package or a plain one alike")
    func localFolderIsItem() {
        let app = Self.entry("/Applications/Xcode.app", kind: .directory)
        #expect(Self.icon(app) == .item(packageType: .applicationBundle))
        #expect(
            Self.icon(Self.entry("/Users/probe/Music", kind: .directory)) == .item(packageType: nil)
        )
        let drive = Self.entry("/Volumes/NASBackup/Photos", kind: .directory)
        #expect(Self.icon(drive) == .item(packageType: nil))
    }

    @Test("asking for a folder's own icon does not depend on the previews setting")
    func folderIgnoresPreviews() {
        let app = Self.entry("/Applications/Xcode.app", kind: .directory)
        #expect(Self.icon(app, previews: false) == .item(packageType: .applicationBundle))
    }

    @Test("a folder off this Mac is the generic folder, and a package keeps its type")
    func remoteFolder() {
        let share = Self.entry("/Volumes/NAS/Projects", kind: .directory)
        #expect(Self.icon(share) == .folder)
        let app = Self.entry("/Volumes/NAS/Tools.app", kind: .directory)
        #expect(Self.icon(app) == .type(.applicationBundle))
        let overSFTP = Self.entry("/home/probe/Tools.app", kind: .directory, backend: Self.sftp)
        #expect(Self.icon(overSFTP) == .type(.applicationBundle))
        let inArchive = Self.entry(
            "/inner",
            kind: .directory,
            backend: .archive(forArchiveAt: "/Users/probe/a.zip")
        )
        #expect(Self.icon(inArchive) == .folder)
    }

    @Test("a dataless folder is not read for its icon")
    func datalessFolder() {
        let drive = "/Users/probe/Library/Mobile Documents/com~apple~CloudDocs/"
        #expect(Self.icon(Self.entry(drive + "Old", kind: .directory, dataless: true)) == .folder)
        let bundle = Self.entry(drive + "Notes.rtfd", kind: .directory, dataless: true)
        #expect(Self.icon(bundle) == .type(.rtfd))
    }

    @Test("a symlink to a folder is the generic folder, never followed")
    func symlinkToFolder() {
        #expect(
            Self.icon(Self.entry("/Users/probe/link", kind: .symlink, target: .directory)) == .folder
        )
    }

    // MARK: - Files

    @Test("an image, a movie and a PDF on this Mac get a picture of the content")
    func previewedTypes() {
        #expect(Self.icon(Self.entry("/Users/probe/a.png")) == .thumbnail(fallback: .png))
        #expect(Self.icon(Self.entry("/Users/probe/IMG_0234.HEIC")) == .thumbnail(fallback: .heic))
        #expect(
            Self.icon(Self.entry("/Users/probe/clip.mov")) == .thumbnail(fallback: .quickTimeMovie)
        )
        #expect(Self.icon(Self.entry("/Users/probe/receipt.pdf")) == .thumbnail(fallback: .pdf))
        #expect(Self.icon(Self.entry("/Volumes/NASBackup/a.jpg")) == .thumbnail(fallback: .jpeg))
    }

    @Test("text and audio keep their type icon, which says more at row size")
    func notPreviewed() {
        #expect(Self.icon(Self.entry("/Users/probe/notes.txt")) == .type(.plainText))
        #expect(Self.icon(Self.entry("/Users/probe/data.json")) == .type(.json))
        #expect(Self.icon(Self.entry("/Users/probe/voice.wav")) == .type(.wav))
        #expect(Self.icon(Self.entry("/Users/probe/archive.zip")) == .type(.zip))
    }

    @Test("the previews setting turns the picture off")
    func previewsOff() {
        #expect(Self.icon(Self.entry("/Users/probe/a.png"), previews: false) == .type(.png))
    }

    @Test("an image off this Mac, or not downloaded, keeps its type icon")
    func imageNotHere() {
        #expect(Self.icon(Self.entry("/Volumes/NAS/a.png")) == .type(.png))
        #expect(Self.icon(Self.entry("/home/probe/a.png", backend: Self.sftp)) == .type(.png))
        #expect(
            Self.icon(Self.entry("/Users/probe/Library/CloudStorage/Box-Box/a.png", dataless: true))
                == .type(.png)
        )
        let inArchive = Self.entry("/a.png", backend: .archive(forArchiveAt: "/Users/probe/a.zip"))
        #expect(Self.icon(inArchive) == .type(.png))
    }

    @Test("a symlink to an image keeps its type icon")
    func symlinkToImage() {
        #expect(
            Self.icon(Self.entry("/Users/probe/a.png", kind: .symlink, target: .file)) == .type(.png)
        )
    }

    @Test("a name with no extension is plain data")
    func noExtension() {
        #expect(Self.icon(Self.entry("/Users/probe/Makefile")) == .type(.data))
    }

    @Test("an unreadable mount table is treated as a share")
    func noMounts() {
        let entry = Self.entry("/Users/probe/a.png")
        #expect(RowIcon.of(entry, mounts: [], pictureSide: 16) == .type(.png))
        let folder = Self.entry("/Users/probe/Music", kind: .directory)
        #expect(RowIcon.of(folder, mounts: [], pictureSide: 16) == .folder)
    }

    /// The library keeps pictures of its own, so nothing here depends on where the original is.
    @Test("the Photos library's files get the library's own picture, in a row and in a tile")
    func photosLibrary() {
        let photo = Self.entry("/2023/2023-04/IMG_0089.HEIC", backend: .photos)
        let movie = Self.entry("/Albums/Trips/IMG_0089.MOV", backend: .photos)
        for side in [16.0, 128] {
            #expect(Self.icon(photo, side: side) == .photo(fallback: .heic))
            #expect(Self.icon(movie, side: side) == .photo(fallback: .quickTimeMovie))
        }
        #expect(Self.icon(photo, previews: false) == .type(.heic))
        #expect(Self.icon(Self.entry("/2023", kind: .directory, backend: .photos)) == .folder)
    }

    // MARK: - At a tile's size

    @Test(
        "from the size a page can be read at, text, sound, documents and a README are asked for too"
    )
    func tilesAskForEverything() {
        for name in [
            "notes.txt",
            "data.json",
            "song.mp3",
            "letter.docx",
            "Geneva.ttf",
            "README",
            "a.zip"
        ] {
            let entry = Self.entry("/Users/probe/\(name)")
            let type = RowIcon.fileType(of: name)
            #expect(Self.icon(entry, side: 20) == .type(type), "\(name)")
            #expect(Self.icon(entry, side: RowIcon.pageSide - 1) == .type(type), "\(name)")
            #expect(
                Self.icon(entry, side: RowIcon.pageSide) == .thumbnail(fallback: type),
                "\(name)"
            )
        }
    }

    @Test("a tile reads no more places than a row does")
    func tilesKeepTheLimits() {
        let side: CGFloat = 128
        #expect(Self.icon(Self.entry("/Volumes/NAS/a.txt"), side: side) == .type(.plainText))
        #expect(
            Self.icon(Self.entry("/home/a.txt", backend: Self.sftp), side: side) == .type(.plainText)
        )
        let dataless = Self.entry("/Users/probe/a.txt", dataless: true)
        #expect(Self.icon(dataless, side: side) == .type(.plainText))
        #expect(Self.icon(Self.entry("/Users/probe/a.txt"), previews: false) == .type(.plainText))
        let link = Self.entry("/Users/probe/a.txt", kind: .symlink, target: .file)
        #expect(Self.icon(link, side: side) == .type(.plainText))
    }

    @Test("a large web page or XML file keeps its type icon, and large text and images do not")
    func largeMarkup() {
        let limit = RowIcon.markupByteLimit
        for name in ["page.html", "page.xhtml", "feed.xml", "page.webarchive"] {
            let type = RowIcon.fileType(of: name)
            let atLimit = Self.entry("/Users/probe/\(name)", bytes: limit)
            #expect(Self.icon(atLimit, side: 128) == .thumbnail(fallback: type), "\(name)")
            let over = Self.entry("/Users/probe/\(name)", bytes: limit + 1)
            #expect(Self.icon(over, side: 128) == .type(type), "\(name)")
        }
        // An SVG is XML too, and an image first.
        for name in ["huge.log", "huge.json", "huge.svg", "huge.png"] {
            let entry = Self.entry("/Users/probe/\(name)", bytes: limit * 100)
            let type = RowIcon.fileType(of: name)
            #expect(Self.icon(entry, side: 128) == .thumbnail(fallback: type), "\(name)")
        }
    }

    @Test("a .ts file is asked at every size, since a recording has a picture")
    func transportStream() throws {
        let type = RowIcon.fileType(of: "a.ts")
        // The premise: macOS takes it for a video. If this fails, the comments about it are out of date.
        try #require(type.conforms(to: .movie))
        #expect(Self.icon(Self.entry("/Users/probe/a.ts")) == .thumbnail(fallback: type))
        #expect(Self.icon(Self.entry("/Users/probe/a.ts"), side: 128) == .thumbnail(fallback: type))
    }

    @Test("text by its type or by its name may be drawn as text, at a tile's size alone")
    func drawnAsText() {
        for name in ["a.css", "a.yml", "main.go", "main.rs", "index.ts", "index.mts", "Makefile"] {
            #expect(RowIcon.mayBeDrawnAsText(name, pictureSide: 128), "\(name)")
            #expect(!RowIcon.mayBeDrawnAsText(name, pictureSide: 20), "\(name)")
        }
        for name in ["a.zip", "a.png", "broken.svg", "clip.mkv", "tool", "a.unknownext"] {
            #expect(!RowIcon.mayBeDrawnAsText(name, pictureSide: 128), "\(name)")
        }
    }

    // MARK: - The size of a picture

    private static func size(
        _ width: CGFloat,
        _ height: CGFloat,
        _ name: String = "a.png",
        side: CGFloat = 128,
        scale: CGFloat = 2
    ) -> CGSize? {
        RowIcon.pictureSize(
            pixels: CGSize(width: width, height: height),
            ofFileNamed: name,
            pictureSide: side,
            scale: scale
        )
    }

    @Test("a picture as large as was asked for fills the square at the screen's scale")
    func fullSizePicture() {
        #expect(Self.size(256, 171) == CGSize(width: 128, height: 85.5))
        #expect(Self.size(171, 256) == CGSize(width: 85.5, height: 128))
        #expect(Self.size(128, 85, scale: 1) == CGSize(width: 128, height: 85))
        // Quick Look answered 255 for a font asked at 256: not a small picture.
        #expect(Self.size(255, 160) == CGSize(width: 127.5, height: 80))
    }

    @Test("a smaller image is drawn a pixel to a point, and never over the square")
    func smallImage() {
        #expect(Self.size(16, 16) == CGSize(width: 16, height: 16))
        #expect(Self.size(100, 50) == CGSize(width: 100, height: 50))
        #expect(Self.size(200, 100) == CGSize(width: 128, height: 64))
        // In a row, where the same icon was drawn at half its size.
        #expect(Self.size(16, 16, side: 16) == CGSize(width: 16, height: 16))
    }

    /// PhotoKit gives 64 pixels for a row's 32, and a picture a pixel off is one asked for at its size.
    @Test("a picture larger than was asked for is drawn as large as the square")
    func largePicture() {
        #expect(Self.size(48, 64, side: 16) == CGSize(width: 12, height: 16))
        #expect(Self.size(64, 48, side: 20) == CGSize(width: 20, height: 15))
        #expect(Self.size(257, 128) == CGSize(width: 128.5, height: 64))
    }

    @Test("a cover or a frame that would not fill half the square leaves the type icon")
    func smallCover() {
        #expect(Self.size(16, 16, "song.m4a") == nil)
        #expect(Self.size(63, 63, "song.m4a") == nil)
        #expect(Self.size(64, 64, "song.m4a") == CGSize(width: 64, height: 64))
        #expect(Self.size(300, 300, "song.mp3", side: 256) == CGSize(width: 256, height: 256))
        #expect(Self.size(64, 48, "clip.mp4") == CGSize(width: 64, height: 48))
        #expect(Self.size(0, 0) == nil)
    }
}
