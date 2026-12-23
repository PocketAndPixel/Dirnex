import Foundation
import Testing

@testable import DirnexCore

/// How large a picture is drawn while the one for another size of tile loads (PLAN.md §M47 Slice 6).
@Suite("Row icon standing in for another size")
struct RowIconStandInTests {
    private static func standIn(
        _ pixels: CGFloat, askedAt askedSide: CGFloat, _ name: String = "a.png", side: CGFloat
    ) -> CGSize? {
        RowIcon.standInSize(
            pixels: CGSize(width: pixels, height: pixels / 2), askedSide: askedSide,
            ofFileNamed: name, pictureSide: side, scale: 2
        )
    }

    @Test("a picture that filled its square fills the next one, larger or smaller")
    func standInFillsTheSquare() {
        #expect(Self.standIn(256, askedAt: 128, side: 256) == CGSize(width: 256, height: 128))
        #expect(Self.standIn(256, askedAt: 128, side: 64) == CGSize(width: 64, height: 32))
        #expect(Self.standIn(255, askedAt: 128, side: 256) == CGSize(width: 256, height: 128))
    }

    /// Whatever is asked for next is made from the same few pixels, so its size is known already.
    @Test("a small original is drawn at the size its own picture will be", arguments: [
        16, 60, 100, 200
    ])
    func standInOfASmallOriginal(original: CGFloat) {
        for side in [64, 128, 192] as [CGFloat] {
            let loaded = min(original, side * 2)
            let picture = RowIcon.pictureSize(
                pixels: CGSize(width: loaded, height: loaded / 2),
                ofFileNamed: "a.png", pictureSide: side, scale: 2
            )
            #expect(Self.standIn(original, askedAt: 256, side: side) == picture, "\(side)")
        }
    }

    @Test("a cover that may be too small for the next size leaves the type icon")
    func standInOfACover() {
        #expect(Self.standIn(100, askedAt: 64, "song.m4a", side: 192) != nil)
        #expect(Self.standIn(100, askedAt: 64, "song.m4a", side: 256) == nil)
        #expect(Self.standIn(100, askedAt: 64, "small.png", side: 256) != nil)
        #expect(Self.standIn(0, askedAt: 64, side: 128) == nil)
    }
}
