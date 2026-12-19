import Foundation

/// Who signed an app (PLAN.md §M46 ▸ Slice 9), from what the Security framework reads of its signature.
///
/// **The app reads, and this says what it read**, as with a photo or a PDF: the app asks
/// `SecCodeCopySigningInformation` for the signing information and hands over its plain values, and the
/// tests hand over values made by hand in the shapes the 244 apps on the development Mac gave on
/// 2026-12-18. The signature is read, never validated: validating hashes every file in the bundle, which
/// takes minutes for Xcode. So this says who signed the app, not whether the seal still holds.
public struct CodeSignature: Equatable, Sendable {
    /// The signing identifier, usually the bundle id. `nil` for code that is not signed at all.
    public var identifier: String?
    /// The developer's team, where the signer has one.
    public var teamIdentifier: String?
    /// The certificates' names, the signer's first, then the authorities above it: "Developer ID
    /// Application: Example Ltd (ABCDE12345)", "Developer ID Certification Authority", "Apple Root CA".
    public var certificateNames: [String]
    /// `SecCodeSignatureFlags`' bits, which the app's tests hold the constants below to.
    public var flags: UInt32
    /// When Apple's time server says it was signed, where it was asked: a Developer ID signature asks.
    public var timestamp: Date?
    /// When the signing Mac's clock said it was signed.
    public var signingTime: Date?

    public init(
        identifier: String?,
        teamIdentifier: String? = nil,
        certificateNames: [String] = [],
        flags: UInt32 = 0,
        timestamp: Date? = nil,
        signingTime: Date? = nil
    ) {
        self.identifier = identifier
        self.teamIdentifier = teamIdentifier
        self.certificateNames = certificateNames
        self.flags = flags
        self.timestamp = timestamp
        self.signingTime = signingTime
    }

    /// `kSecCodeSignatureAdhoc`: signed with no identity, as a build on the Mac that made it is.
    public static let adHocFlag: UInt32 = 0x0002
    /// `kSecCodeSignatureRuntime`: the hardened runtime, which notarization requires.
    public static let runtimeFlag: UInt32 = 0x1_0000

    /// Who signed it, as a person would ask.
    public enum Kind: Equatable, Sendable {
        case unsigned
        /// Signed with no identity: 9 of the 244 apps, Chrome's web apps among them.
        case adHoc
        /// Apple's own software.
        case apple
        case macAppStore
        /// An iPhone or iPad app from the App Store, run on a Mac with Apple silicon.
        case iOSAppStore
        case testFlight
        /// A developer's own signature for apps given out outside the App Store, with the developer's name.
        case developerID(String)
        /// A developer's signature for a build that runs only on the Macs registered to them.
        case development(String)
        /// A developer's signature for a build sent to the App Store, before Apple signs it again.
        case distribution(String)
        /// A certificate this does not know, by its name.
        case other(String)
    }

    public var kind: Kind {
        guard identifier != nil else { return .unsigned }
        guard flags & Self.adHocFlag == 0, let signer = certificateNames.first else { return .adHoc }
        switch signer {
        // "Software Signing" before macOS 10.15, "macOS Software Signing" since.
        case "Software Signing", "macOS Software Signing": return .apple
        case "Apple Mac OS Application Signing": return .macAppStore
        case "Apple iPhone OS Application Signing": return .iOSAppStore
        case "TestFlight Beta Distribution": return .testFlight
        default: break
        }
        let (role, name) = Self.split(signer)
        switch role {
        case "Developer ID Application": return .developerID(name)
        case "Apple Development", "Mac Developer": return .development(name)
        case "Apple Distribution", "3rd Party Mac Developer Application": return .distribution(name)
        default: return .other(signer)
        }
    }

    public var hasHardenedRuntime: Bool {
        flags & Self.runtimeFlag != 0
    }

    /// When it was signed: Apple's timestamp where there is one, which the signer cannot set, and the
    /// signing Mac's clock otherwise.
    public var date: Date? {
        timestamp ?? signingTime
    }

    /// "Developer ID Application: Example Ltd (ABCDE12345)" as its role, "Developer ID Application",
    /// and the name, "Example Ltd", without the team or certificate id in brackets after it.
    private static func split(_ signer: String) -> (role: String, name: String) {
        guard let colon = signer.range(of: ": ") else { return (signer, "") }
        var name = String(signer[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
            name = String(name[..<open.lowerBound])
        }
        return (String(signer[..<colon.lowerBound]), name)
    }
}
