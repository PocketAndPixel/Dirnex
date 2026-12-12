import Foundation

/// The palettes and objects of a PGS epoch as its segments arrive, and the picture a composition makes of
/// them (docs/PGS-SUBTITLES.md, which the decoder is written from).
///
/// It holds an object as the run-length data it came as, and undoes it only for the picture asked for: a
/// track brings two sets a second at its busiest, and only the one showing is drawn.
struct PGSDecoder {
    /// An object's size and its data as far as it has come.
    private struct Object {
        let width: Int
        let height: Int
        var data: [UInt8]
        /// How much of its data is still to come, which a later part may not go past.
        var remaining: Int
    }

    /// The entries sent for each palette, by its number; an index never sent is clear.
    private var palettes: [Int: [PGSColor]] = [:]
    private var objects: [Int: Object] = [:]

    /// What one epoch may hold.
    static let paletteLimit = 8
    static let objectLimit = 64

    /// Take a palette or an object segment.
    mutating func take(_ segment: PGSSegment) {
        switch segment.kind {
        case .palette: takePalette(segment.body)
        case .object: takeObject(segment.body)
        case .composition, .window, .end: break
        }
    }

    /// Drop everything sent so far, as an epoch starts.
    mutating func startAfresh() {
        palettes = [:]
        objects = [:]
    }

    private mutating func takePalette(_ body: [UInt8]) {
        var reader = PGSByteReader(body)
        guard let number = reader.number(1), reader.number(1) != nil,
              palettes[number] != nil || palettes.count < Self.paletteLimit
        else { return }
        var colors = palettes[number] ?? Array(repeating: .clear, count: 256)
        while let index = reader.number(1), let luma = reader.number(1), let red = reader.number(1),
              let blue = reader.number(1), let opacity = reader.number(1) {
            colors[index] = PGSColor(
                luma: luma,
                redDifference: red,
                blueDifference: blue,
                opacity: opacity
            )
        }
        palettes[number] = colors
    }

    private mutating func takeObject(_ body: [UInt8]) {
        var reader = PGSByteReader(body)
        guard let number = reader.number(2), reader.number(1) != nil, let place = reader.number(1)
        else { return }
        guard place & 0x80 != 0 else {
            // A later part, joined to what came before it.
            guard var object = objects[number], reader.remaining <= object.remaining else { return }
            object.remaining -= reader.remaining
            // Taken out first, so the data grows where it is.
            objects[number] = nil
            object.data += reader.rest()
            objects[number] = object
            return
        }
        // The length counts the width and the height after it.
        guard let stated = reader.number(3), let width = reader.number(2), let height = reader.number(
                  2
              ),
              width > 0, height > 0, reader.remaining <= stated - 4,
              objects[number] != nil || objects.count < Self.objectLimit
        else { return }
        let remaining = stated - 4 - reader.remaining
        objects[number] = Object(
            width: width,
            height: height,
            data: Array(reader.rest()),
            remaining: remaining
        )
    }

    /// What `composition` shows, or `nil` when it shows nothing: it names no object, or its palette or
    /// every object it names is missing, as in a damaged stream or one joined partway.
    func picture(_ composition: PGSComposition) -> SubtitlePicture? {
        guard !composition.placements.isEmpty, let palette = palettes[composition.palette]
        else { return nil }
        let colors = palette.map { $0.pixel(isStandardDefinition: composition.height <= 576) }
        let parts = composition.placements.compactMap { placement in
            part(placement, on: composition, colors: colors)
        }
        guard !parts.isEmpty else { return nil }
        return SubtitlePicture(
            frameWidth: composition.width,
            frameHeight: composition.height,
            parts: parts
        )
    }

    private func part(
        _ placement: PGSComposition.Placement,
        on composition: PGSComposition,
        colors: [UInt32]
    ) -> SubtitlePicture.Part? {
        guard let object = objects[placement.object], placement.x < composition.width,
              placement.y < composition.height, object.width <= composition.width,
              object.height <= composition.height
        else { return nil }
        let pixels = Self.pixels(
            object.data,
            width: object.width,
            height: object.height,
            colors: colors
        )
        guard let crop = placement.crop else {
            return SubtitlePicture.Part(
                x: placement.x,
                y: placement.y,
                width: object.width,
                height: object.height,
                pixels: pixels
            )
        }
        let columns = crop.x..<max(crop.x, min(object.width, crop.x + crop.width))
        let rows = crop.y..<max(crop.y, min(object.height, crop.y + crop.height))
        guard !columns.isEmpty, !rows.isEmpty else { return nil }
        return SubtitlePicture.Part(
            x: placement.x,
            y: placement.y,
            width: columns.count,
            height: rows.count,
            pixels: rows.flatMap { row in
                pixels[
                    (row * object.width + columns.lowerBound)..<(
                        row * object.width + columns.upperBound
                    )
                ]
            }
        )
    }

    /// An object's pixels from its runs. Each row ends where the data says, so a short row keeps clear
    /// pixels to its end and a long one is cut, and data that stops early leaves the rest clear.
    static func pixels(_ data: [UInt8], width: Int, height: Int, colors: [UInt32]) -> [UInt32] {
        var pixels = [UInt32](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBufferPointer { pixels in
            data.withUnsafeBufferPointer { data in
                var at = 0
                var row = 0
                var column = 0
                while at < data.count, row < height {
                    var color = Int(data[at])
                    var count = 1
                    at += 1
                    if color == 0 {
                        guard at < data.count else { return }
                        let flags = data[at]
                        at += 1
                        count = Int(flags & 0x3F)
                        if flags & 0x40 != 0 {
                            guard at < data.count else { return }
                            count = count << 8 | Int(data[at])
                            at += 1
                        }
                        if flags & 0x80 != 0 {
                            guard at < data.count else { return }
                            color = Int(data[at])
                            at += 1
                        }
                        if count == 0 {
                            row += 1
                            column = 0
                            continue
                        }
                    }
                    let end = min(width, column + count)
                    let pixel = colors[color]
                    if pixel != 0 {
                        for index in column..<max(column, end) {
                            pixels[row * width + index] = pixel
                        }
                    }
                    column = end
                }
            }
        }
        return pixels
    }
}

/// A palette entry, as the stream gives it: luma, the two colour differences, and opacity.
struct PGSColor: Equatable, Sendable {
    let luma: Int
    let redDifference: Int
    let blueDifference: Int
    let opacity: Int

    static let clear = PGSColor(luma: 16, redDifference: 128, blueDifference: 128, opacity: 0)

    /// The colour as `0xAARRGGBB`, its parts multiplied by its opacity: from video-range luma and
    /// chroma by BT.601's matrix for a standard-definition frame, and BT.709's for a larger one. The
    /// constants are each standard's weights of red and blue in luma.
    func pixel(isStandardDefinition: Bool) -> UInt32 {
        let (red, blue) = isStandardDefinition ? (0.299, 0.114) : (0.2126, 0.0722)
        let green = 1 - red - blue
        let luma = Double(luma - 16) / 219
        let redDifference = Double(redDifference - 128) / 224
        let blueDifference = Double(blueDifference - 128) / 224
        let opacity = Double(opacity) / 255
        func part(_ value: Double) -> UInt32 {
            UInt32((min(1, max(0, value)) * opacity * 255).rounded())
        }
        let redPart = part(luma + 2 * (1 - red) * redDifference)
        let greenPart = part(
            luma - 2 * (1 - red) * red / green * redDifference
                - 2 * (1 - blue) * blue / green * blueDifference
        )
        let bluePart = part(luma + 2 * (1 - blue) * blueDifference)
        return UInt32((opacity * 255).rounded()) << 24 | redPart << 16 | greenPart << 8 | bluePart
    }
}
