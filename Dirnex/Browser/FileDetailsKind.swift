import DirnexCore
import Foundation

/// Which of a file's own details Dirnex reads, by its name: a film's, a song's, a picture's or a PDF's
/// (PLAN.md §M46). Get Info's fifth tab and Quick View's Metadata tab (Slice 12) ask the same question,
/// so a file has the one answer in both.
///
/// An app is not here: Get Info's App tab is for a folder, and Quick View does not describe one.
enum FileDetailsKind: Equatable, Sendable {
    case film
    case sound
    case photo
    case pdf

    /// The kind a file named `name` may be read as, `nil` for any other. A name is one kind at most, in
    /// this order, which is the order Get Info has always offered its tabs in.
    ///
    /// The name settles it for every kind but a GoPro RAW's: `.gpr` is not GoPro's alone, so a file so
    /// named is a picture only once its bytes say so, which ``of(fileAt:)`` reads. Ask this first where a
    /// cloud placeholder has yet to be turned away, and that once it has.
    @MainActor
    static func of(fileNamed name: String) -> FileDetailsKind? {
        let suffix = (name as NSString).pathExtension.lowercased()
        if AttributesController.filmExtensions.contains(suffix) { return .film }
        if AttributesController.soundExtensions.contains(suffix) { return .sound }
        if AttributesController.photoExtensions.contains(suffix) { return .photo }
        // macOS gives `.gpr` no type, so ImageIO's names leave it out, though ImageIO reads a GoPro
        // RAW's metadata whole (PLAN.md §M46 ▸ Slice 13).
        if GoProRAW.namesGoProRAW(name) { return .photo }
        return suffix == "pdf" ? .pdf : nil
    }

    /// The kind the file at `url` is read as, `nil` for any other: ``of(fileNamed:)``, with a `.gpr`'s
    /// first four bytes read to say it is GoPro's (`GoProRAW.isGoProRAW(fileAt:)`). No other file is
    /// read. A cloud placeholder is the caller's to turn away first, since reading one downloads it.
    @MainActor
    static func of(fileAt url: URL) -> FileDetailsKind? {
        let name = url.lastPathComponent
        guard let kind = of(fileNamed: name) else { return nil }
        if GoProRAW.namesGoProRAW(name), !GoProRAW.isGoProRAW(fileAt: url) { return nil }
        return kind
    }

    /// What the tab says while the file is read.
    var readingNote: String {
        switch self {
        case .film:
            String(
                localized: "Reading the film’s tracks…",
                comment: "Get Info's Video tab, while the film's headers are being read."
            )
        case .sound:
            String(
                localized: "Reading the file’s tags…",
                comment: "Get Info's Audio tab, while the song's tags are being read."
            )
        case .photo:
            String(
                localized: "Reading the picture’s details…",
                comment: "Get Info's Image tab, while the photo's metadata is being read."
            )
        case .pdf:
            String(
                localized: "Reading the document…",
                comment: "Get Info's PDF tab, while the document is being read."
            )
        }
    }

    /// What the tab says when the file is damaged or not what its name says.
    var failureNote: String {
        switch self {
        case .film:
            String(
                localized: "Couldn’t read this film’s tracks.",
                comment: "Get Info's Video tab, when the file is damaged or not the film its name says."
            )
        case .sound:
            String(
                localized: "Couldn’t read this file’s tags.",
                comment: "Get Info's Audio tab, when the file is damaged or not the sound its name says."
            )
        case .photo:
            String(
                localized: "Couldn’t read this picture’s details.",
                comment: "Get Info's Image tab, when the file is damaged or not the picture its name says."
            )
        case .pdf:
            String(
                localized: "Couldn’t read this document.",
                comment: "Get Info's PDF tab, when the file is damaged or not the PDF its name says."
            )
        }
    }
}
