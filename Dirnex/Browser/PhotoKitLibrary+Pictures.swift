import AppKit
import DirnexCore
import Photos

extension PhotosBackend {
    /// The system Photos library, one for the app: there is only one library, and what a window has read
    /// of it another can use. It is also how the loader of the rows' pictures, which serves every window,
    /// finds the listing a row came from (``assetIdentifier(at:)``).
    static let system = PhotosBackend(
        transport: PhotoKitLibrary(),
        undatedTitle: PhotosPresentation.undatedTitle,
        albumsTitle: PhotosPresentation.albumsTitle
    )
}

/// The Photos library's own pictures of its photos and videos, for a row's icon and a tile (PLAN.md §M47
/// Slice 7).
///
/// Photos keeps small copies of everything in the library on this Mac, so a picture costs no read of an
/// original. Measured 2026-12-23 with the network refused, six at a time: 1.7–2.1 ms each at every size of
/// tile, where Quick Look took 21 ms for a JPEG and 106 for a RAW file.
extension PhotoKitLibrary {
    /// The picture of the original at `path`, its longer side `pixels` long, or `nil` when the library has
    /// none on this Mac. PhotoKit gives no fewer than 64 pixels.
    ///
    /// **An edited photo is drawn as it was taken**, since the row is the original: it is what F3 shows
    /// and F5 copies. It also keeps the picture true for as long as it is kept, where an edit in Photos
    /// would leave the edited one out of date with nothing in the row's date or size to say so. If the
    /// library has only the edited picture here, that one says more than an icon.
    ///
    /// Blocks for a few milliseconds, so it is called off the main thread.
    @Sendable
    static func picture(ofOriginalAt path: VFSPath, pixels: Int) -> CGImage? {
        guard hasAccess,
              let identifier = try? PhotosBackend.system.assetIdentifier(at: path),
              let asset = PHAsset.fetchAssets(
                  withLocalIdentifiers: [identifier],
                  options: libraryOptions()
              ).firstObject
        else { return nil }
        if asset.hasAdjustments, let asTaken = picture(
            of: asset,
            version: .unadjusted,
            pixels: pixels
        ) {
            return asTaken
        }
        return picture(of: asset, version: .current, pixels: pixels)
    }

    private static func picture(
        of asset: PHAsset,
        version: PHImageRequestOptionsVersion,
        pixels: Int
    ) -> CGImage? {
        var answer: CGImage?
        // Synchronous, so it calls back once, on this thread, before it returns.
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: pixels, height: pixels),
            contentMode: .aspectFit,
            options: pictureOptions(version: version)
        ) { image, _ in
            answer = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return answer
    }

    /// The options a picture is asked for with. **The network is refused**, which is what makes scrolling
    /// a folder of photos download nothing: a picture the library does not have here is no picture.
    static func pictureOptions(version: PHImageRequestOptionsVersion) -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.version = version
        return options
    }
}
