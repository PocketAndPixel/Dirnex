extension PhotoDetails {
    /// Reads ImageIO's answer for one picture of a file.
    ///
    /// - Parameters:
    ///   - properties: `CGImageSourceCopyPropertiesAtIndex` for the picture shown, which for a HEIF is
    ///     the primary one rather than the first.
    ///   - fileContents: `CGImageSourceCopyProperties`, the whole file's, where its `{FileContents}`
    ///     lists the gain map beside each picture.
    ///   - imageIndex: which picture `properties` is.
    ///   - imageCount: `CGImageSourceGetCount`.
    public init(
        properties: [String: Any],
        fileContents: [String: Any] = [:],
        imageIndex: Int = 0,
        imageCount: Int = 1
    ) {
        self.init()
        let tiff = ImagePropertyValue.dictionary(properties[ImageIOKey.tiff])
        let exif = ImagePropertyValue.dictionary(properties[ImageIOKey.exif])
        readPicture(properties, tiff: tiff)
        self.imageCount = max(1, imageCount)
        isAnimated = self.imageCount > 1 && [
            ImageIOKey.gif,
            ImageIOKey.png,
            ImageIOKey.webP,
            ImageIOKey.heics
        ]
        .contains { ImagePropertyValue.dictionary(properties[$0])[ImageIOKey.delayTime] != nil }
        hasGainMap = Self.hasGainMap(fileContents, imageIndex: imageIndex)
        readCamera(
            tiff: tiff, exif: exif,
            exifAux: ImagePropertyValue.dictionary(properties[ImageIOKey.exifAux])
        )
        let iptc = ImagePropertyValue.dictionary(properties[ImageIOKey.iptc])
        dateTaken = Self.dateTaken(exif: exif, iptc: iptc)
        location = Self.location(ImagePropertyValue.dictionary(properties[ImageIOKey.gps]))
        readWords(
            iptc: iptc, tiff: tiff,
            png: ImagePropertyValue.dictionary(properties[ImageIOKey.png])
        )
    }

    /// The size, the orientation and the colour.
    private mutating func readPicture(_ properties: [String: Any], tiff: [String: Any]) {
        pixelWidth = ImagePropertyValue.positiveInteger(properties[ImageIOKey.pixelWidth])
        pixelHeight = ImagePropertyValue.positiveInteger(properties[ImageIOKey.pixelHeight])
        if pixelWidth == nil || pixelHeight == nil,
           let crop = Self.cropSize(ImagePropertyValue.dictionary(properties[ImageIOKey.dng])) {
            (pixelWidth, pixelHeight) = crop
        }
        let orientation = ImagePropertyValue.integer(properties[ImageIOKey.orientation])
            ?? ImagePropertyValue.integer(tiff[ImageIOKey.orientation])
        if let orientation, (1...8).contains(orientation) { self.orientation = orientation }
        colorModel = ImagePropertyValue.text(properties[ImageIOKey.colorModel]).flatMap(
            ColorModel.init(rawValue:)
        )
        bitDepth = ImagePropertyValue.positiveInteger(properties[ImageIOKey.depth])
        profileName = ImagePropertyValue.text(properties[ImageIOKey.profileName])
        hasAlpha = ImagePropertyValue.flag(properties[ImageIOKey.hasAlpha]) ?? false
    }

    /// The camera, its lens and the exposure. A Nikon names its lens in `{ExifAux}` and EXIF 2.3 in
    /// `{Exif}`: 1 298 and 25 of the 3 482 pictures read.
    private mutating func readCamera(
        tiff: [String: Any],
        exif: [String: Any],
        exifAux: [String: Any]
    ) {
        cameraMake = ImagePropertyValue.text(tiff[ImageIOKey.make])
        cameraModel = ImagePropertyValue.text(tiff[ImageIOKey.model])
        lens = ImagePropertyValue.text(exif[ImageIOKey.lensModel])
            ?? ImagePropertyValue.text(exifAux[ImageIOKey.lensModel])
        exposureTime = ImagePropertyValue.positiveNumber(exif[ImageIOKey.exposureTime])
        fNumber = ImagePropertyValue.positiveNumber(exif[ImageIOKey.fNumber])
        iso = ImagePropertyValue.positiveInteger(exif[ImageIOKey.isoSpeedRatings])
        exposureBias = ImagePropertyValue.number(exif[ImageIOKey.exposureBias])
        focalLength = ImagePropertyValue.positiveNumber(exif[ImageIOKey.focalLength])
        focalLengthIn35mmFilm = ImagePropertyValue.positiveInteger(
            exif[ImageIOKey.focalLengthIn35mmFilm]
        )
        flashFired = ImagePropertyValue.integer(exif[ImageIOKey.flash]).flatMap(Self.flashFired)
    }

    /// The title, the caption, the keywords, the rating, who made it and who owns it, and what wrote it.
    ///
    /// EXIF's `UserComment` is not read as a caption: the comments on the development Mac were NULs,
    /// "Screenshot" or a firmware's version. The TIFF's `ImageDescription` is not read here either, but
    /// ImageIO folds it into IPTC's caption, so a GoPro's path to the file on its card is the caption,
    /// `DCIM\100GOPRO\GOPR0001.JPG`. It is shown as written (Oleg, PLAN.md §M46 ▸ Slice 13).
    private mutating func readWords(iptc: [String: Any], tiff: [String: Any], png: [String: Any]) {
        title = ImagePropertyValue.text(iptc[ImageIOKey.objectName])
        caption = ImagePropertyValue.text(iptc[ImageIOKey.captionAbstract])
        keywords = ImagePropertyValue.texts(iptc[ImageIOKey.keywords])
        rating = ImagePropertyValue.integer(iptc[ImageIOKey.starRating])
            .flatMap { $0 == -1 || (1...5).contains($0) ? $0 : nil }
        creators = ImagePropertyValue.texts(iptc[ImageIOKey.byline])
        if creators.isEmpty { creators = ImagePropertyValue.texts(tiff[ImageIOKey.artist]) }
        // ImageIO gives a PNG's `Author` as the creator only once the file has XMP too, so it is read
        // here either way, or an edit that adds XMP would seem to add a creator (probed 2026-12-19).
        if creators.isEmpty { creators = ImagePropertyValue.texts(png[ImageIOKey.author]) }
        copyright = ImagePropertyValue.text(iptc[ImageIOKey.copyrightNotice])
            ?? ImagePropertyValue.text(tiff[ImageIOKey.copyright])
        software = ImagePropertyValue.text(tiff[ImageIOKey.software])
            ?? ImagePropertyValue.text(png[ImageIOKey.software])
    }

    /// The size a DNG's own tags give its picture, `nil` unless they give a width and a height above zero.
    ///
    /// The size for a picture ImageIO reads the metadata of but never decodes, which gives it no
    /// `PixelWidth`: a GoPro RAW (PLAN.md §M46 ▸ Slice 13). Its `DefaultCropSize` was 4 000 × 3 000 in both
    /// HERO7 files read, the size of the JPEG the camera wrote beside each. The DNG and the ARW read the
    /// same day gave a `PixelWidth`, which wins where there is one.
    static func cropSize(_ dng: [String: Any]) -> (width: Int, height: Int)? {
        guard let values = dng[ImageIOKey.defaultCropSize] as? [Any], values.count == 2,
              let width = ImagePropertyValue.positiveInteger(values[0]),
              let height = ImagePropertyValue.positiveInteger(values[1])
        else { return nil }
        return (width, height)
    }

    /// EXIF's flash field: bit 0 says it fired, and bit 5 that there is no flash to fire.
    static func flashFired(_ flash: Int) -> Bool? {
        flash & 0x20 != 0 ? nil : flash & 1 != 0
    }

    /// When the shutter went: EXIF's original time, else when it was digitized (a scan's), else the
    /// date IPTC gives, each with the offset written beside it.
    static func dateTaken(exif: [String: Any], iptc: [String: Any]) -> PhotoDate? {
        if let text = ImagePropertyValue.text(exif[ImageIOKey.dateTimeOriginal]),
           let date = PhotoDate(
               exif: text,
               offset: ImagePropertyValue.text(exif[ImageIOKey.offsetTimeOriginal])
           ) {
            return date
        }
        if let text = ImagePropertyValue.text(exif[ImageIOKey.dateTimeDigitized]),
           let date = PhotoDate(
               exif: text,
               offset: ImagePropertyValue.text(exif[ImageIOKey.offsetTimeDigitized])
           ) {
            return date
        }
        return ImagePropertyValue.text(iptc[ImageIOKey.dateCreated]).flatMap {
            PhotoDate(iptcDate: $0, time: ImagePropertyValue.text(iptc[ImageIOKey.timeCreated]))
        }
    }

    /// The place, with each coordinate's sign from its hemisphere. A coordinate ImageIO already signed
    /// keeps its sign where the hemisphere is missing.
    static func location(_ gps: [String: Any]) -> PhotoLocation? {
        guard let latitude = ImagePropertyValue.number(gps[ImageIOKey.latitude]),
              let longitude = ImagePropertyValue.number(gps[ImageIOKey.longitude]) else { return nil }
        func signed(_ value: Double, _ reference: Any?, negative: String) -> Double {
            guard let reference = ImagePropertyValue.text(reference)?.uppercased() else { return value }
            return reference.hasPrefix(negative) ? -abs(value) : abs(value)
        }
        let altitude = ImagePropertyValue.number(gps[ImageIOKey.altitude]).map { metres in
            ImagePropertyValue.integer(gps[ImageIOKey.altitudeRef]) == 1 ? -abs(metres) : metres
        }
        return PhotoLocation(
            latitude: signed(latitude, gps[ImageIOKey.latitudeRef], negative: "S"),
            longitude: signed(longitude, gps[ImageIOKey.longitudeRef], negative: "W"),
            altitude: altitude
        )
    }

    /// Whether the picture at `imageIndex` has Apple's gain map or ISO's beside it.
    static func hasGainMap(_ fileContents: [String: Any], imageIndex: Int) -> Bool {
        let images = ImagePropertyValue.dictionary(fileContents[ImageIOKey.fileContents])[
            ImageIOKey.images
        ]
        guard let images = images as? [Any] else { return false }
        let entries = images.map(ImagePropertyValue.dictionary)
        let entry = entries.first { ImagePropertyValue.integer($0[ImageIOKey.imageIndex]) == imageIndex }
            ?? (entries.indices.contains(imageIndex) ? entries[imageIndex] : [:])
        guard let auxiliary = entry[ImageIOKey.auxiliaryData] as? [Any] else { return false }
        return auxiliary.contains {
            let type = ImagePropertyValue.text(
                ImagePropertyValue.dictionary($0)[ImageIOKey.auxiliaryDataType]
            )
            return type == ImageIOKey.hdrGainMap || type == ImageIOKey.isoGainMap
        }
    }
}
