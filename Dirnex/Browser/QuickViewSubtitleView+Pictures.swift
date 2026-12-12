import AppKit
import DirnexCore

/// A PGS track's pictures over the film's (PLAN.md §M45 ▸ Slice 8): where the disc put them, as large as
/// its frame is on the picture.
extension QuickViewSubtitleView {
    /// One object of a display set as an image, and its place on the disc's frame.
    struct PictureImage {
        let image: CGImage
        let part: SubtitlePicture.Part
        let frame: CGSize

        /// The objects of `picture`, each as an image.
        static func images(_ picture: SubtitlePicture) -> [Self] {
            let frame = CGSize(width: picture.frameWidth, height: picture.frameHeight)
            return picture.parts.compactMap { part in
                image(part).map { Self(image: $0, part: part, frame: frame) }
            }
        }

        /// The part's pixels, `0xAARRGGBB` with the colours multiplied by the opacity, as Core Graphics
        /// reads them from a little-endian word.
        private static func image(_ part: SubtitlePicture.Part) -> CGImage? {
            let data = part.pixels.withUnsafeBytes { Data($0) }
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let provider = CGDataProvider(data: data as CFData)
            else { return nil }
            return CGImage(
                width: part.width,
                height: part.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: part.width * 4,
                space: space,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.union(
                    CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                ),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            )
        }
    }

    /// An image and where in the view it goes.
    struct PictureDrawing {
        let image: CGImage
        let rect: NSRect
    }

    /// `images` placed in the view, whose picture fills `picture` of `bounds`.
    ///
    /// The disc's frame is laid over the picture, centred and just large enough to cover it: a rip has the
    /// disc's width, and its height too unless the black bars were cut off (1920 × 804 of 1920 × 1080), which
    /// leaves the frame standing past the picture above and below. So a line the disc put on a bar falls on
    /// the view's own bar where it has one, and where it has none, the set's objects are moved together, no
    /// further than it takes, to lie inside the view.
    static func place(_ images: [PictureImage], picture: NSRect, bounds: NSRect) -> [PictureDrawing] {
        var drawings = images.map { image in
            let scale = max(picture.width / image.frame.width, picture.height / image.frame.height)
            let left = picture.midX - image.frame.width * scale / 2
            let top = picture.midY + image.frame.height * scale / 2
            return PictureDrawing(image: image.image, rect: NSRect(
                x: left + CGFloat(image.part.x) * scale,
                y: top - CGFloat(image.part.y + image.part.height) * scale,
                width: CGFloat(image.part.width) * scale,
                height: CGFloat(image.part.height) * scale
            ))
        }
        guard let first = drawings.first else { return [] }
        let whole = drawings.dropFirst().reduce(first.rect) { $0.union($1.rect) }
        let move = CGVector(
            dx: inside(whole.minX, whole.width, bounds.minX, bounds.width) - whole.minX,
            dy: inside(whole.minY, whole.height, bounds.minY, bounds.height) - whole.minY
        )
        if move != .zero {
            drawings = drawings.map {
                PictureDrawing(image: $0.image, rect: $0.rect.offsetBy(dx: move.dx, dy: move.dy))
            }
        }
        return drawings
    }

    /// Where a stretch `length` long from `start` starts once moved inside the one `room` long from
    /// `origin`, or centred on it when longer.
    private static func inside(
        _ start: CGFloat,
        _ length: CGFloat,
        _ origin: CGFloat,
        _ room: CGFloat
    ) -> CGFloat {
        guard length <= room else { return origin + (room - length) / 2 }
        return min(max(start, origin), origin + room - length)
    }
}
