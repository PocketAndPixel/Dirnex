import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// The line that gives a white page an edge on a white pane (PLAN.md §M47 Slice 4).
@MainActor
@Suite("The edge of a tile's picture")
struct PictureEdgeTests {
    /// A white square, with its corners cut off or not.
    private static func white(side: Int, isRound: Bool = false) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        if isRound { context.fillEllipse(in: square) } else { context.fill(square) }
        return try #require(context.makeImage())
    }

    /// The red of the pixel `x` across and `y` down, as it is stored. `NSBitmapImageRep.colorAt` answers
    /// in a color space of its own, where 204 of 255 came back as 0.84.
    private static func red(of image: CGImage, _ x: Int, _ y: Int) throws -> UInt8 {
        try #require(image.bitsPerPixel == 32 && image.alphaInfo == .premultipliedLast)
        let data = try #require(image.dataProvider?.data as Data?)
        return data[y * image.bytesPerRow + x * 4]
    }

    @Test("a filled picture is given a line on its outermost pixels, and nothing inside changes")
    func filled() throws {
        let edged = try PictureEdge.added(to: Self.white(side: 40))
        #expect(edged.width == 40 && edged.height == 40)
        for (x, y) in [(0, 0), (39, 39), (0, 20), (39, 20), (20, 0), (20, 39)] {
            #expect(try Self.red(of: edged, x, y) == 204, "\(x), \(y)")
        }
        for (x, y) in [(1, 1), (38, 38), (20, 20)] {
            #expect(try Self.red(of: edged, x, y) == 255, "\(x), \(y)")
        }
    }

    @Test("a picture see-through in its corners comes back as it was")
    func shaped() throws {
        let logo = try Self.white(side: 40, isRound: true)
        #expect(PictureEdge.added(to: logo) === logo)
    }

    @Test("the loader draws it at a tile's size in the light appearance, and nowhere else", arguments: [
        (128.0, NSAppearance.Name.aqua, true), (128, .darkAqua, false), (16, .aqua, false)
    ])
    func whereItIsDrawn(side: CGFloat, look: NSAppearance.Name, isDrawn: Bool) async throws {
        let file = FileManager.default.temporaryDirectory.appending(
            path: "edge-\(UUID().uuidString).png"
        )
        defer { try? FileManager.default.removeItem(at: file) }
        let png = try NSBitmapImageRep(cgImage: Self.white(side: 512)).representation(
            using: .png,
            properties: [:]
        )
        try #require(png).write(to: file)
        let loader = RowIconLoader.shared
        let key = loader.key(
            for: Handoff.entry(.local(file.path)), kind: .thumbnail, pointSize: side, scale: 2,
            appearance: try #require(NSAppearance(named: look))
        )
        var arrived = loader.image(for: key)
        try await settleUntil(within: .seconds(60)) {
            arrived = arrived ?? loader.image(for: key)
            return arrived != nil
        }
        let picture = try #require(arrived?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(picture.width == Int(side) * 2)
        #expect(try Self.red(of: picture, 0, 0) == (isDrawn ? 204 : 255))
        #expect(try Self.red(of: picture, picture.width / 2, picture.height / 2) == 255)
    }
}
