import AppKit
import DirnexCore

/// A hairline around a tile's picture, so that a white page has an edge on a white pane (PLAN.md §M47
/// Slice 4). Without it a text file's tile was its first lines scattered over the background, and an empty
/// one was nothing at all (seen 2026-12-22 in the light appearance). In the dark one a page stands out by
/// itself.
///
/// Drawn into the picture as it loads, and not by the tile, so that scrolling costs nothing more.
enum PictureEdge {
    private static let ink = CGColor(gray: 0, alpha: 0.2)

    /// Whether a picture for a row or a tile of this side is given one, in this appearance.
    nonisolated static func isDrawn(pictureSide: CGFloat, inAppearance name: String) -> Bool {
        guard pictureSide >= RowIcon.pageSide else { return false }
        return [NSAppearance.Name.aqua, .accessibilityHighContrastAqua].contains { $0.rawValue == name }
    }

    /// `picture` with the line on its outermost pixels, or as it came where it is see-through in a
    /// corner: a logo or an icon has a shape of its own, and a box around it would be a second one.
    nonisolated static func added(to picture: CGImage) -> CGImage {
        let width = picture.width, height = picture.height
        let own = picture.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        guard width > 2, height > 2, let space = own ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return picture }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(picture, in: frame)
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return picture }
        let isFilled = [0, height - 1].allSatisfy { row in
            [0, width - 1].allSatisfy { bytes[row * context.bytesPerRow + $0 * 4 + 3] == 255 }
        }
        guard isFilled else { return picture }
        context.setStrokeColor(ink)
        context.stroke(frame.insetBy(dx: 0.5, dy: 0.5), width: 1)
        return context.makeImage() ?? picture
    }
}
