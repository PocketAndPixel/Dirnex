import AppKit
import DirnexCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Dirnex

/// Get Info's Image tab over pictures ImageIO itself wrote for each test (PLAN.md §M46 ▸ Slice 3): a
/// JPEG with a camera, a place and words, a PNG with transparency, an animated GIF, and what gets no
/// tab. The values are made up, and the place is a public landmark.
@Suite("Get Info ▸ the Image tab over real files")
@MainActor
struct PhotoTabTests {
    private var readsEnglish: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
    }

    // MARK: - Pictures

    /// A folder of its own for one test.
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "PhotoTab-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// An 8 × 4 picture, red, with `alpha` where asked.
    private func picture(alpha: Bool = false) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: alpha ? 0.5 : 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        return try #require(context.makeImage())
    }

    /// Writes `frames` pictures of `type` to `url`, each with `properties`, and the file `fileProperties`.
    private func write(
        _ type: UTType,
        to url: URL,
        frames: Int = 1,
        alpha: Bool = false,
        properties: [String: Any] = [:],
        fileProperties: [String: Any] = [:]
    ) throws {
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, frames, nil)
        )
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
        for _ in 0..<frames {
            CGImageDestinationAddImage(
                destination,
                try picture(alpha: alpha),
                properties as CFDictionary
            )
        }
        #expect(CGImageDestinationFinalize(destination))
    }

    private func controller(for url: URL) throws -> AttributesController {
        let entry = try LocalBackend().stat(at: .local(url.path))
        return try AttributesController(snapshot: AttributesSnapshot.read(entry))
    }

    private func tabView(of controller: AttributesController) throws -> NSTabView {
        var queue = [controller.view]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let tabs = view as? NSTabView { return tabs }
            queue += view.subviews
        }
        throw CocoaError(.featureUnsupported)
    }

    private func views(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views)
    }

    private func waitForFields(of controller: AttributesController) async throws -> [
        PhotoDetailsText.Field
    ] {
        _ = controller.view // The tab, and the read behind it, are made with the view.
        for _ in 0..<200 where controller.photoFields == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(controller.photoFields)
    }

    // MARK: - The tab

    @Test("a JPEG gets an Image tab, last: its words, when and where, its camera, and its picture")
    func jpegTab() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appending(path: "Harbour.jpg")
        try write(.jpeg, to: photo, properties: [
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Example",
                kCGImagePropertyTIFFModel as String: "Example Camera X1"
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifExposureTime as String: 1.0 / 125,
                kCGImagePropertyExifFNumber as String: 8,
                kCGImagePropertyExifISOSpeedRatings as String: [200],
                kCGImagePropertyExifFocalLength as String: 35,
                kCGImagePropertyExifFlash as String: 16,
                kCGImagePropertyExifDateTimeOriginal as String: "2021:06:01 10:20:30",
                kCGImagePropertyExifOffsetTimeOriginal as String: "+02:00"
            ],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 48.858222,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 2.2945,
                kCGImagePropertyGPSLongitudeRef as String: "E",
                kCGImagePropertyGPSAltitude as String: 35,
                kCGImagePropertyGPSAltitudeRef as String: 0
            ],
            kCGImagePropertyIPTCDictionary as String: [
                kCGImagePropertyIPTCObjectName as String: "Harbour at Dawn",
                kCGImagePropertyIPTCKeywords as String: ["harbour", "boats"],
                kCGImagePropertyIPTCStarRating as String: 4
            ]
        ])

        let controller = try controller(for: photo)
        let tabs = try tabView(of: controller)
        #expect(tabs.numberOfTabViewItems == 5)
        #expect(controller.offersPhotoTab && !controller.offersFilmTab && !controller.offersSoundTab)

        let values = try await waitForFields(of: controller).map(\.value)
        let taken = try #require(PhotoDate(exif: "2021:06:01 10:20:30", offset: "+02:00"))
        let place = try #require(PhotoLocation(latitude: 48.858222, longitude: 2.2945))
        #expect(Array(values.prefix(5)) == [
            "Harbour at Dawn", "harbour, boats", "★★★★☆", PhotoDetailsText.date(taken),
            PhotoDetailsText.place(place)
        ])
        #expect(values.contains("Example Camera X1"), "the model names its maker")
        #expect(
            values.contains { $0.hasPrefix(
                PhotoDetailsText.exposureTime(1.0 / 125) + " · f/8 · ISO 200"
            ) }
        )
        #expect(values.contains("4 × 8"), "8 × 4 stored, turned upright")
        if readsEnglish {
            #expect(tabs.tabViewItems.last?.label == "Image")
            #expect(values.contains("Did not fire") && values.contains("35 mm"))
        }

        let maps = try #require(controller.mapsURL)
        #expect(maps.absoluteString.hasPrefix("maps://?ll=48.858222,2.2945&q=Harbour.jpg"))
        let container = try #require(tabs.tabViewItems.last?.view)
        let buttons = views(in: container).compactMap { $0 as? NSButton }
        #expect(
            buttons.count == 1 && buttons.first?.action == #selector(
                AttributesController.showPhotoInMaps(_:)
            )
        )
    }

    @Test("a PNG says its transparency, and an animated GIF its frames")
    func pngAndGIF() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = folder.appending(path: "logo.png")
        try write(.png, to: png, alpha: true)
        let pngFields = try await waitForFields(of: controller(for: png))
        let color = try #require(pngFields.last { $0.value.hasPrefix("RGB") }?.value)
        #expect(
            color.components(separatedBy: " · ").count == 4,
            "RGB, the depth, the profile and the alpha"
        )

        let gif = folder.appending(path: "spinner.gif")
        try write(
            .gif, to: gif, frames: 3,
            properties: [
                kCGImagePropertyGIFDictionary as String: [
                    kCGImagePropertyGIFDelayTime as String: 0.1
                ]
            ],
            fileProperties: [
                kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFLoopCount as String: 0]
            ]
        )
        let gifFields = try await waitForFields(of: controller(for: gif))
        #expect(gifFields.contains { $0.value == "3" })
        if readsEnglish { #expect(
            gifFields.contains(PhotoDetailsText.Field(label: "Frames:", value: "3"))
        ) }
    }

    @Test(
        "anything else keeps four tabs: a picture's bytes under another name, a folder named like one"
    )
    func noPhotoTab() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = folder.appending(path: "notes.txt")
        try write(.jpeg, to: text)
        let album = folder.appending(path: "Holiday.jpg")
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: false)

        #expect(try tabView(of: controller(for: text)).numberOfTabViewItems == 4)
        #expect(try tabView(of: controller(for: album)).numberOfTabViewItems == 4)
        #expect(try !controller(for: album).offersPhotoTab)
    }

    @Test("a file the name promised and the bytes do not deliver says so in the tab")
    func damagedPicture() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appending(path: "broken.jpg")
        try Data("not a picture at all".utf8).write(to: photo)

        let controller = try controller(for: photo)
        let tabs = try tabView(of: controller)
        #expect(tabs.numberOfTabViewItems == 5)
        let container = try #require(tabs.tabViewItems.last?.view)
        let failure = String(
            localized: "Couldn’t read this picture’s details.",
            comment: "Get Info's Image tab, when the file is damaged or not the picture its name says."
        )
        func texts() -> [String] { views(in: container).compactMap { ($0 as? NSTextField)?.stringValue } }
        for _ in 0..<200 where !texts().contains(failure) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(texts().contains(failure))
        #expect(controller.photoFields == nil)
    }
}
