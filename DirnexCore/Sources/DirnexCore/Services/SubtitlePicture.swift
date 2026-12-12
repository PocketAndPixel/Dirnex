import Foundation

/// A subtitle that is a picture rather than text: what one PGS display set puts on the screen (PLAN.md
/// §M45 ▸ Slice 8).
public struct SubtitlePicture: Hashable, Sendable {
    /// One of the set's objects: where it goes on the frame, and its pixels.
    public struct Part: Hashable, Sendable {
        /// The place of its top left corner, from the frame's.
        public let x: Int
        public let y: Int
        public let width: Int
        public let height: Int
        /// Its rows from the top, each pixel `0xAARRGGBB` with the colours multiplied by the opacity.
        public let pixels: [UInt32]

        public init(x: Int, y: Int, width: Int, height: Int, pixels: [UInt32]) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.pixels = pixels
        }
    }

    /// The frame the parts are placed on: the disc's, 1920 × 1080 in every track seen, which a film cropped
    /// to fewer rows is narrower than.
    public let frameWidth: Int
    public let frameHeight: Int
    public let parts: [Part]

    public init(frameWidth: Int, frameHeight: Int, parts: [Part]) {
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.parts = parts
    }
}
