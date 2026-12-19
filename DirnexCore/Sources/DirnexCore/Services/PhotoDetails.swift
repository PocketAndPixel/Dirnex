/// What Get Info's Image tab says of a photo (PLAN.md §M46 ▸ Slice 3): the picture's size and colour,
/// the camera and its exposure, when and where it was taken, and what a person wrote about it.
///
/// **ImageIO reads the file and this reads ImageIO's answer** (`init(properties:fileContents:…)`): the
/// app hands over the dictionaries `CGImageSourceCopyPropertiesAtIndex` and `CGImageSourceCopyProperties`
/// return, and the tests hand over dictionaries made by hand, shaped as the 3 482 pictures read on the
/// development Mac on 2026-12-16 answered. ImageIO already folds XMP into the dictionary's IPTC part, so
/// a caption, keywords or a rating written as XMP alone is found there, and nothing here reads XMP.
///
/// Every part is optional, since a phone, a scanner and a paint program each leave out most of it.
/// Numbers stay numbers: the app words them in the user's language.
public struct PhotoDetails: Equatable, Sendable {
    // MARK: The picture

    /// The size as stored, before the orientation turns it. For a GoPro RAW, which ImageIO never
    /// decodes, the size its DNG tags crop the sensor to.
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    /// EXIF's orientation, 1 to 8, and 1 where the file does not say.
    public var orientation = 1
    public var colorModel: ColorModel?
    /// Bits a channel: 8 for a JPEG, 16 for a Nikon's NEF.
    public var bitDepth: Int?
    /// The colour profile's name, "Display P3".
    public var profileName: String?
    public var hasAlpha = false
    /// Whether a gain map lies beside the picture, which makes it an HDR photo where a screen can show
    /// one: an iPhone's, or an Android phone's Ultra HDR.
    public var hasGainMap = false
    /// How many pictures the file holds: an animation's frames, a TIFF's pages, an icon's sizes.
    public var imageCount = 1
    /// Whether the pictures are an animation's frames, which a GIF's, an APNG's, a WebP's or a HEIF
    /// sequence's say by their delays.
    public var isAnimated = false
    /// What the pages after the first say, in their order, where the file is a TIFF of several. An edit
    /// writes the same fields into every page (Oleg, 2026-12-19; `PhotoMetadataSave`), so the save has to
    /// know what each one held. Empty for every other format, whose later pictures are an animation's
    /// frames or stand beside the one shown.
    public var laterPages: [PhotoDetails] = []

    // MARK: The camera

    /// "NIKON CORPORATION", as the camera writes it.
    public var cameraMake: String?
    /// "NIKON D5500".
    public var cameraModel: String?
    /// "AF-S DX Nikkor 18-140mm f/3.5-5.6G ED VR".
    public var lens: String?
    /// Seconds.
    public var exposureTime: Double?
    public var fNumber: Double?
    public var iso: Int?
    /// In stops, `nil` where the file says nothing and 0 where it says none.
    public var exposureBias: Double?
    /// Millimetres, the lens's own.
    public var focalLength: Double?
    /// What the same view takes on 35 mm film.
    public var focalLengthIn35mmFilm: Int?
    /// Whether the flash fired, `nil` where the camera has none or does not say.
    public var flashFired: Bool?

    // MARK: When and where

    public var dateTaken: PhotoDate?
    public var location: PhotoLocation?

    // MARK: What a person wrote

    public var title: String?
    public var caption: String?
    public var keywords: [String] = []
    /// 1 to 5 stars, or −1 for a photo marked rejected; `nil` for one not rated, which XMP writes as 0
    /// and every NEF on the development Mac does.
    public var rating: Int?
    public var creators: [String] = []
    public var copyright: String?
    /// The program that wrote the file, or the phone's system: "Adobe Photoshop Lightroom 6.7 (Windows)",
    /// "26.6.1".
    public var software: String?

    public init() {}

    /// The colour model ImageIO names.
    public enum ColorModel: String, Equatable, Sendable {
        case rgb = "RGB"
        case gray = "Gray"
        case cmyk = "CMYK"
        case lab = "Lab"
    }

    /// The size as the picture is shown, turned by its orientation: a phone held upright stores 4032 ×
    /// 3024 and is seen as 3024 × 4032.
    public var displayedSize: (width: Int, height: Int)? {
        guard let pixelWidth, let pixelHeight else { return nil }
        return (5...8).contains(orientation)
            ? (pixelHeight, pixelWidth) : (pixelWidth, pixelHeight)
    }

    /// The camera in one name: "NIKON D5500" where the model already names its maker, as Nikon's and
    /// Canon's do, and "Apple iPhone 17 Pro" or "motorola Moto G (5) Plus" where it does not.
    public var camera: String? {
        guard let cameraModel else { return cameraMake }
        guard let cameraMake else { return cameraModel }
        let brand = cameraMake.split(separator: " ").first.map(String.init) ?? cameraMake
        if cameraModel.lowercased().hasPrefix(brand.lowercased()) { return cameraModel }
        return "\(cameraMake) \(cameraModel)"
    }

    /// Whether there is anything to say beyond the picture's size and colour.
    public var hasCameraDetails: Bool {
        camera != nil || lens != nil || exposureTime != nil || fNumber != nil || iso != nil
            || focalLength != nil
    }
}
