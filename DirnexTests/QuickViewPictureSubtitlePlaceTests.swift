import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// Where a PGS set goes over the film (PLAN.md §M45 ▸ Slice 8): as the disc placed it on its frame, whose
/// bars a rip often leaves out.
@Suite("Quick View picture subtitle places")
@MainActor
struct QuickViewPictureSubtitlePlaceTests {
    /// Where boxes of the frame go, for a film of `size` shown in `bounds`.
    private func places(
        _ boxes: [NSRect],
        film size: CGSize,
        in bounds: CGSize
    ) -> [NSRect] {
        let view = QuickViewSubtitleView(frame: NSRect(origin: .zero, size: bounds))
        view.pictureSize = size
        view.show([SubtitleCue(start: 0, picture: SubtitlePicture(
            frameWidth: 1920,
            frameHeight: 1080,
            parts: boxes.map {
                SubtitlePicture.Part(
                    x: Int($0.minX), y: Int($0.minY), width: Int($0.width), height: Int($0.height),
                    pixels: Array(repeating: 0xFFFFFFFF, count: Int($0.width * $0.height))
                )
            }
        ))])
        return view.pictureDrawings.map(\.rect)
    }

    @Test(
        "the disc's frame covers the film: whole for a whole rip, past it for one with its bars cut off"
    )
    func coversThePicture() {
        let line = NSRect(x: 600, y: 900, width: 720, height: 60)
        let whole = CGSize(width: 1920, height: 1080)
        #expect(places([line], film: whole, in: CGSize(width: 960, height: 540))
            == [NSRect(x: 300, y: 60, width: 360, height: 30)])
        // A 720p rip is drawn the same, and so is one in a view with bars of its own.
        #expect(
            places(
                [line],
                film: CGSize(width: 1280, height: 720),
                in: CGSize(width: 960, height: 640)
            )
                == [NSRect(x: 300, y: 110, width: 360, height: 30)]
        )
        // 1920 × 800: the frame stands 140 rows past the film above and below, on the view's bars here.
        let wide = CGSize(width: 1920, height: 800)
        let low = NSRect(x: 600, y: 1000, width: 720, height: 60)
        #expect(places([low], film: wide, in: CGSize(width: 1920, height: 1080))
            == [NSRect(x: 600, y: 20, width: 720, height: 60)])
    }

    @Test("a set that would fall outside the view is moved in, its objects together")
    func movedInside() {
        let wide = CGSize(width: 1920, height: 800)
        let bounds = CGSize(width: 1920, height: 800)
        let low = NSRect(x: 600, y: 1000, width: 720, height: 60)
        let high = NSRect(x: 600, y: 900, width: 720, height: 60)
        // The lowest row lies 120 under the view's edge.
        #expect(
            places([low], film: wide, in: bounds) == [NSRect(x: 600, y: 0, width: 720, height: 60)]
        )
        #expect(places([low, high], film: wide, in: bounds) == [
            NSRect(x: 600, y: 0, width: 720, height: 60),
            NSRect(x: 600, y: 100, width: 720, height: 60)
        ])
        // A film narrower than the disc's frame, with a line wider than the view: centred on it.
        let tall = CGSize(width: 1080, height: 1080)
        #expect(places([NSRect(x: 0, y: 500, width: 1400, height: 10)], film: tall, in: tall)
            == [NSRect(x: -160, y: 570, width: 1400, height: 10)])
        #expect(places([], film: wide, in: bounds).isEmpty)
    }
}
