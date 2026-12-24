import Foundation
import Testing

@testable import DirnexCore

/// Which asset a row's picture is of (``PhotosBackend/assetIdentifier(at:)``, PLAN.md §M47 Slice 7), and
/// what asking costs, which is what the asking was shaped by.
@Suite("Photos pictures")
struct PhotosPicturesTests {
    private func backend(_ library: FakePhotosLibrary) -> PhotosBackend {
        PhotosBackend(transport: library, timeZone: TimeZone(secondsFromGMT: 0) ?? .current)
    }

    private func path(_ raw: String) -> VFSPath {
        VFSPath(backend: .photos, path: raw)
    }

    @Test("a Live Photo's photo and its movie are both rows of the one asset")
    func livePhoto() throws {
        let photos = backend(FakePhotosLibrary(PhotosProbeLibrary.all))
        let live = PhotosProbeLibrary.livePhoto.asset.identifier
        #expect(try photos.assetIdentifier(at: path("/2023/2023-04/IMG_0089.HEIC")) == live)
        #expect(try photos.assetIdentifier(at: path("/2023/2023-04/IMG_0089.MOV")) == live)
        let clip = path("/2026/2026-08/IMG_0226.MOV")
        #expect(
            try photos.assetIdentifier(at: clip) == PhotosProbeLibrary.longVideo.asset.identifier
        )
    }

    @Test("a photo in an album is the same asset as in its month")
    func inAlbum() throws {
        let library = FakePhotosLibrary(PhotosProbeLibrary.all)
        library.install(PhotosProbeLibrary.albums)
        let photos = backend(library)
        let row = path("/Albums/Trips (2)/Lisbon/IMG_0089.HEIC")
        #expect(
            try photos.assetIdentifier(at: row) == PhotosProbeLibrary.livePhoto.asset.identifier
        )
    }

    @Test("a folder, a name that is not there and another backend's path have no asset")
    func notAnOriginal() {
        let library = FakePhotosLibrary(PhotosProbeLibrary.all)
        library.install(PhotosProbeLibrary.albums)
        let photos = backend(library)
        for raw in [
            "/",
            "/2023",
            "/2023/2023-04",
            "/2023/2023-04/IMG_1.HEIC",
            "/Albums",
            "/Albums/Nature"
        ] {
            #expect(throws: VFSError.self, "\(raw)") { try photos.assetIdentifier(at: path(raw)) }
        }
        // A name that is there, so that only the backend can be what is wrong with it.
        #expect(throws: VFSError.self) {
            try photos.assetIdentifier(at: .local("/2023/2023-04/IMG_0089.HEIC"))
        }
    }

    @Test("a listed folder's pictures read no names, though the library has changed since")
    func readsTheLastListing() throws {
        let library = FakePhotosLibrary(PhotosProbeLibrary.all)
        library.install(PhotosProbeLibrary.albums)
        let photos = backend(library)
        let month = try photos.listDirectory(at: path("/2026/2026-08"))
        let album = try photos.listDirectory(at: path("/Albums/Nature"))
        try #require(month.count == 3 && album.count == 2)
        let names = library.resourceRequests.count
        let levels = library.levelRequests.count

        for row in month + album {
            // As while iCloud brings in new photos: a change between any two rows.
            library.token = Data(UUID().uuidString.utf8)
            _ = try photos.assetIdentifier(at: row.path)
        }
        #expect(library.resourceRequests.count == names)
        #expect(library.levelRequests.count == levels)

        // The control: any other verb reads the changed library again.
        _ = try photos.stat(at: month[0].path)
        #expect(library.resourceRequests.count == names + 1)
    }

    /// The number a colliding name gets is its place in the listing, so a photo added in front of one moves
    /// it. The row on screen is still the listing's until the pane lists again.
    @Test("a row means what it meant when it was listed, until the folder is listed again")
    func followsTheListing() throws {
        let library = FakePhotosLibrary(PhotosProbeLibrary.all)
        let photos = backend(library)
        let row = path("/2023/2023-04/IMG_0089.HEIC")
        _ = try photos.listDirectory(at: path("/2023/2023-04"))

        library.stored.append(FakePhotosLibrary.Stored(
            asset: PhotosAsset(
                identifier: "EARLIER/L0/001",
                captureDate: PhotosProbeLibrary.date("2023-04-30T09:00:00.000Z")
            ),
            resources: [PhotosResource(kind: .photo, originalFilename: "IMG_0089.HEIC", byteSize: 5)]
        ))
        library.token = Data("7013".utf8)
        let live = PhotosProbeLibrary.livePhoto.asset.identifier
        #expect(try photos.assetIdentifier(at: row) == live)

        _ = try photos.listDirectory(at: path("/2023/2023-04"))
        #expect(try photos.assetIdentifier(at: row) == "EARLIER/L0/001")
        #expect(try photos.assetIdentifier(at: path("/2023/2023-04/IMG_0089 (2).HEIC")) == live)
    }

    @Test("a folder read for a picture under an old listing's token misleads no later listing")
    func readUnderAnOldToken() throws {
        let library = FakePhotosLibrary(PhotosProbeLibrary.all)
        let photos = backend(library)
        _ = try photos.listDirectory(at: path("/2026/2026-08"))
        library.token = Data("7013".utf8)
        // Never listed, so it is read now, and kept beside August under August's token.
        _ = try photos.assetIdentifier(at: path("/2023/2023-04/IMG_0089.HEIC"))
        library.stored.removeAll { $0.asset == PhotosProbeLibrary.livePhoto.asset }
        #expect(throws: VFSError.notFound(path("/2023/2023-04"))) {
            try photos.listDirectory(at: path("/2023/2023-04"))
        }
    }
}
