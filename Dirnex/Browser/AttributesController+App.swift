import AppKit
import DirnexCore
import Security

/// The App tab: an app's version, bundle id, the processors and system it runs on, and who signed it
/// (PLAN.md §M46 ▸ Slice 9).
///
/// The PDF tab's sibling (``AttributesController+PDF``): last, filled once the read is done, and offered
/// only for an `.app` folder on this Mac. The core reads the Info.plist and the program's Mach-O headers
/// (`AppDetails`); the Security framework reads the signature here, without checking it, since a check
/// hashes every file in the bundle and Get Info only says what the signature claims.
extension AttributesController {
    /// Whether the item gets an App tab: a folder named `.app`, not a link to one and not a cloud
    /// placeholder, which reading would download.
    var offersAppTab: Bool {
        snapshot.entry.kind == .directory && !snapshot.entry.isDataless && !snapshot.isSymlink
            && (snapshot.entry.name as NSString).pathExtension.lowercased() == "app"
    }

    /// The tab's content: a note while the app is read, then what it says.
    func makeAppTab() -> NSView {
        makeMediaTab(
            reading: String(
                localized: "Reading the app…",
                comment: "Get Info's App tab, while the app is being read."
            ),
            failure: String(
                localized: "Couldn’t read this app. Its Info.plist is missing or damaged.",
                comment: "Get Info's App tab, when the bundle has no Info.plist it can read."
            ),
            read: { try AppRead(url: $0) },
            pane: { $0.makeAppPane($1) }
        )
    }

    private func makeAppPane(_ read: AppRead) -> NSView {
        let details = read.details
        let sections = AppDetailsText.sections(details)
        appFields = sections.flatMap(\.self)
        let architectures = AppDetailsText.architectureNames(details.executable)
        return Self.sectionsPane(
            sections,
            toolTip: { $0.label == AppDetailsText.processorsLabel ? architectures : nil }
        )
    }
}

/// What the App tab reads off the main thread: the bundle, and its signature as Security reads it.
struct AppRead: Sendable {
    let details: AppDetails

    init(url: URL) throws {
        var details = try AppDetails(bundleAt: url)
        details.signature = Self.signature(at: url)
        self.details = details
    }

    /// The signature's identity, team, certificates, flags and dates, unchecked; nil where Security
    /// cannot read the bundle at all.
    static func signature(at url: URL) -> CodeSignature? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &information) == errSecSuccess,
              let info = information as? [String: Any] else { return nil }
        let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
        return CodeSignature(
            identifier: info[kSecCodeInfoIdentifier as String] as? String,
            teamIdentifier: info[kSecCodeInfoTeamIdentifier as String] as? String,
            certificateNames: certificates.compactMap { SecCertificateCopySubjectSummary($0) as String? },
            flags: (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0,
            timestamp: info[kSecCodeInfoTimestamp as String] as? Date,
            signingTime: info[kSecCodeInfoTime as String] as? Date
        )
    }
}
