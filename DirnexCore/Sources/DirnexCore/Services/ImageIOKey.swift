/// The names ImageIO gives the parts of a picture's property dictionary, which `PhotoDetails` reads.
///
/// Spelled out here because the core does not import ImageIO (PLAN.md §M46: the frameworks are the
/// app's, the reading of what they answer is the core's). Each is the value of the ImageIO constant
/// named in its comment, and the app's tests hold every one to that constant, so a spelling that
/// drifts fails there rather than reading as a photo that says nothing.
public enum ImageIOKey {
    // MARK: - The image's own

    /// `kCGImagePropertyPixelWidth`: the picture's width as stored, before its orientation.
    public static let pixelWidth = "PixelWidth"
    /// `kCGImagePropertyPixelHeight`.
    public static let pixelHeight = "PixelHeight"
    /// `kCGImagePropertyOrientation`: EXIF's 1 to 8.
    public static let orientation = "Orientation"
    /// `kCGImagePropertyColorModel`: "RGB", "Gray", "CMYK" or "Lab".
    public static let colorModel = "ColorModel"
    /// `kCGImagePropertyDepth`: bits a channel.
    public static let depth = "Depth"
    /// `kCGImagePropertyProfileName`: the colour profile's name, "Display P3".
    public static let profileName = "ProfileName"
    /// `kCGImagePropertyHasAlpha`.
    public static let hasAlpha = "HasAlpha"

    // MARK: - The dictionaries inside it

    /// `kCGImagePropertyTIFFDictionary`.
    public static let tiff = "{TIFF}"
    /// `kCGImagePropertyExifDictionary`.
    public static let exif = "{Exif}"
    /// `kCGImagePropertyExifAuxDictionary`: what a camera adds to EXIF, a Nikon's lens among it.
    public static let exifAux = "{ExifAux}"
    /// `kCGImagePropertyGPSDictionary`.
    public static let gps = "{GPS}"
    /// `kCGImagePropertyIPTCDictionary`. ImageIO fills it from XMP as well as from IPTC's own
    /// records, so a caption Lightroom wrote in XMP alone is found here (probed 2026-12-16).
    public static let iptc = "{IPTC}"
    /// `kCGImagePropertyPNGDictionary`.
    public static let png = "{PNG}"
    /// `kCGImagePropertyGIFDictionary`.
    public static let gif = "{GIF}"
    /// `kCGImagePropertyWebPDictionary`.
    public static let webP = "{WebP}"
    /// `kCGImagePropertyHEICSDictionary`: an image sequence in HEIF.
    public static let heics = "{HEICS}"
    /// `kCGImagePropertyDNGDictionary`: a DNG's own tags, a GoPro RAW's among them.
    public static let dng = "{DNG}"

    // MARK: - TIFF

    /// `kCGImagePropertyTIFFMake`.
    public static let make = "Make"
    /// `kCGImagePropertyTIFFModel`.
    public static let model = "Model"
    /// `kCGImagePropertyTIFFSoftware`, and `kCGImagePropertyPNGSoftware`.
    public static let software = "Software"
    /// `kCGImagePropertyTIFFArtist`.
    public static let artist = "Artist"
    /// `kCGImagePropertyTIFFCopyright`.
    public static let copyright = "Copyright"

    // MARK: - PNG

    /// `kCGImagePropertyPNGAuthor`: the text chunk of that name.
    public static let author = "Author"

    // MARK: - EXIF

    /// `kCGImagePropertyExifExposureTime`: seconds.
    public static let exposureTime = "ExposureTime"
    /// `kCGImagePropertyExifFNumber`.
    public static let fNumber = "FNumber"
    /// `kCGImagePropertyExifISOSpeedRatings`: a list, whose first is the one.
    public static let isoSpeedRatings = "ISOSpeedRatings"
    /// `kCGImagePropertyExifExposureBiasValue`: in stops.
    public static let exposureBias = "ExposureBiasValue"
    /// `kCGImagePropertyExifFocalLength`: millimetres.
    public static let focalLength = "FocalLength"
    /// `kCGImagePropertyExifFocalLenIn35mmFilm`.
    public static let focalLengthIn35mmFilm = "FocalLenIn35mmFilm"
    /// `kCGImagePropertyExifFlash`: EXIF's bit field.
    public static let flash = "Flash"
    /// `kCGImagePropertyExifLensModel`, and `kCGImagePropertyExifAuxLensModel`.
    public static let lensModel = "LensModel"
    /// `kCGImagePropertyExifDateTimeOriginal`: "2026:09:15 12:54:44", the camera's wall clock.
    public static let dateTimeOriginal = "DateTimeOriginal"
    /// `kCGImagePropertyExifDateTimeDigitized`.
    public static let dateTimeDigitized = "DateTimeDigitized"
    /// `kCGImagePropertyExifOffsetTimeOriginal`: "+03:00", that clock's offset from UTC.
    public static let offsetTimeOriginal = "OffsetTimeOriginal"
    /// `kCGImagePropertyExifOffsetTimeDigitized`.
    public static let offsetTimeDigitized = "OffsetTimeDigitized"

    // MARK: - GPS

    /// `kCGImagePropertyGPSLatitude`: degrees, without a sign.
    public static let latitude = "Latitude"
    /// `kCGImagePropertyGPSLatitudeRef`: "N" or "S".
    public static let latitudeRef = "LatitudeRef"
    /// `kCGImagePropertyGPSLongitude`.
    public static let longitude = "Longitude"
    /// `kCGImagePropertyGPSLongitudeRef`: "E" or "W".
    public static let longitudeRef = "LongitudeRef"
    /// `kCGImagePropertyGPSAltitude`: metres, without a sign.
    public static let altitude = "Altitude"
    /// `kCGImagePropertyGPSAltitudeRef`: 0 above the sea, 1 below it.
    public static let altitudeRef = "AltitudeRef"

    // MARK: - DNG

    /// `kCGImagePropertyDNGDefaultCropSize`: the picture's width and height once the sensor's margins are
    /// cropped, before the orientation turns it.
    public static let defaultCropSize = "DefaultCropSize"

    // MARK: - IPTC

    /// `kCGImagePropertyIPTCObjectName`: the title, XMP's `dc:title`.
    public static let objectName = "ObjectName"
    /// `kCGImagePropertyIPTCCaptionAbstract`: XMP's `dc:description`.
    public static let captionAbstract = "Caption/Abstract"
    /// `kCGImagePropertyIPTCKeywords`: a list, XMP's `dc:subject`.
    public static let keywords = "Keywords"
    /// `kCGImagePropertyIPTCStarRating`: XMP's `xmp:Rating`, 0 to 5, and −1 for a photo rejected.
    public static let starRating = "StarRating"
    /// `kCGImagePropertyIPTCByline`: a list, XMP's `dc:creator`.
    public static let byline = "Byline"
    /// `kCGImagePropertyIPTCCopyrightNotice`: XMP's `dc:rights`.
    public static let copyrightNotice = "CopyrightNotice"
    /// `kCGImagePropertyIPTCDateCreated`: "20170717".
    public static let dateCreated = "DateCreated"
    /// `kCGImagePropertyIPTCTimeCreated`: "150918", or "102030+0200" with its offset.
    public static let timeCreated = "TimeCreated"

    // MARK: - Animation

    /// `kCGImagePropertyGIFDelayTime`, and `kCGImagePropertyAPNGDelayTime`, `kCGImagePropertyWebPDelayTime`
    /// and `kCGImagePropertyHEICSDelayTime`: how long a frame stays, which only an animation's have.
    public static let delayTime = "DelayTime"

    // MARK: - The file's contents (`CGImageSourceCopyProperties`)

    /// `kCGImagePropertyFileContentsDictionary`.
    public static let fileContents = "{FileContents}"
    /// `kCGImagePropertyImages`: one dictionary an image.
    public static let images = "Images"
    /// `kCGImagePropertyImageIndex`.
    public static let imageIndex = "ImageIndex"
    /// `kCGImagePropertyAuxiliaryData`: the pictures beside an image, a depth map or a gain map.
    public static let auxiliaryData = "AuxiliaryData"
    /// `kCGImagePropertyAuxiliaryDataType`.
    public static let auxiliaryDataType = "AuxiliaryDataType"
    /// `kCGImageAuxiliaryDataTypeHDRGainMap`: Apple's gain map, which makes a photo HDR.
    public static let hdrGainMap = "kCGImageAuxiliaryDataTypeHDRGainMap"
    /// `kCGImageAuxiliaryDataTypeISOGainMap`: ISO 21496-1's, which an iPhone writes beside Apple's and
    /// an Android phone's Ultra HDR alone.
    public static let isoGainMap = "kCGImageAuxiliaryDataTypeISOGainMap"
}
