import DirnexCore
import Foundation

/// The words Get Info's App tab says an app in (PLAN.md §M46 ▸ Slice 9): what it is, what it runs on, and
/// who signed it. The core reads the bundle, its program and the Security framework's answer into values
/// (`AppDetails`, `CodeSignature`); this lays them out as rows in the user's language.
///
/// A signer's name and a bundle id are the developer's own, and stay as they are, as do Apple's product
/// names, which Apple does not translate either.
enum AppDetailsText {
    typealias Field = SoundDetailsText.Field

    /// The rows in groups, each group under a line. A group with nothing in it is left out.
    static func sections(_ details: AppDetails) -> [[Field]] {
        [identity(details), platform(details), signature(details.signature)].filter { !$0.isEmpty }
    }

    /// Its version, bundle id and copyright.
    static func identity(_ details: AppDetails) -> [Field] {
        var fields: [Field] = []
        PDFDetailsText.add(&fields, PDFDetailsText.versionLabel, version(details))
        PDFDetailsText.add(&fields, String(
            localized: "Bundle ID:",
            comment: "Get Info's App tab: the app's bundle identifier, \"com.example.notes\"."
        ), details.identifier)
        PDFDetailsText.add(&fields, PhotoDetailsText.copyrightLabel, details.copyright)
        return fields
    }

    /// What it was made for, the processors it runs on, and the system it needs.
    static func platform(_ details: AppDetails) -> [Field] {
        var fields: [Field] = []
        PDFDetailsText.add(&fields, String(
            localized: "Made for:",
            comment: "Get Info's App tab: the kind of device the app was made for, \"Mac\" or \"iPhone and iPad\"."
        ), kind(details.kind))
        PDFDetailsText.add(&fields, processorsLabel, processors(details.executable))
        PDFDetailsText.add(&fields, String(
            localized: "Requires:",
            comment: "Get Info's App tab: the oldest system the app runs on, \"macOS 13.0 or later\"."
        ), requirement(details))
        return fields
    }

    /// Who signed it, their team, when, and whether it runs under the hardened runtime, which is not said
    /// of Apple's own.
    static func signature(_ signature: CodeSignature?) -> [Field] {
        guard let signature else { return [] }
        var fields: [Field] = []
        PDFDetailsText.add(&fields, signerLabel, signer(signature.kind))
        guard signature.kind != .unsigned else { return fields }
        PDFDetailsText.add(&fields, String(
            localized: "Team ID:",
            comment: "Get Info's App tab: the ten-character id Apple gave the developer who signed the app."
        ), signature.teamIdentifier)
        PDFDetailsText.add(
            &fields,
            signedLabel,
            signature.date?.formatted(date: .abbreviated, time: .shortened)
        )
        // Apple's own apps are platform binaries, which macOS guards by other means: Calculator's flags are
        // 0, and "No" would read as a weakness it does not have.
        guard signature.kind != .apple else { return fields }
        PDFDetailsText.add(
            &fields,
            hardenedRuntimeLabel,
            signature.hasHardenedRuntime ? yesWord : noWord
        )
        return fields
    }

    // MARK: - Values

    /// "2.4.1 (2410)": the version people read, and the build after it where that is another number.
    static func version(_ details: AppDetails) -> String? {
        switch (details.version, details.build) {
        case let (version?, build?) where build != version: "\(version) (\(build))"
        case let (version?, _): version
        case let (nil, build): build
        }
    }

    static func kind(_ kind: AppDetails.Kind) -> String {
        switch kind {
        case .mac:
            String(
                localized: "Mac",
                comment: "Get Info's App tab, the Made for row: an app made for the Mac."
            )
        case .macCatalyst:
            String(
                localized: "Mac, from an iPad app",
                comment: "Get Info's App tab, the Made for row: an iPad app built for the Mac with Mac Catalyst."
            )
        case .iPhoneAndIPad:
            String(
                localized: "iPhone and iPad",
                comment: "Get Info's App tab, the Made for row: an iPhone or iPad app, run unchanged on a Mac."
            )
        }
    }

    /// The kinds of Mac the program runs on, "Universal: Apple silicon and Intel" as Finder says it, or
    /// what runs a script.
    static func processors(_ executable: AppDetails.Executable) -> String? {
        switch executable {
        case let .machO(file):
            return processors(file.slices.map(\.architecture))
        case let .script(interpreter):
            return String(
                localized: "Any: a script run by \(interpreter)",
                comment: "Get Info's App tab, the Processors row: the app is a script; %@ runs it, \"/bin/sh\"."
            )
        case .missing:
            return String(
                localized: "None: the app has no program",
                comment: "Get Info's App tab, the Processors row: the bundle has no program in it to run."
            )
        case .unknown:
            return nil
        }
    }

    static func processors(_ architectures: [CPUArchitecture]) -> String? {
        var families: [CPUArchitecture.Family] = []
        for family in architectures.map(\.family) where !families.contains(family) {
            families.append(family)
        }
        let order: [CPUArchitecture.Family] = [.appleSilicon, .intel, .intel32, .powerPC, .other]
        families.sort { order.firstIndex(of: $0) ?? 0 < order.firstIndex(of: $1) ?? 0 }
        let names = families.map { family in
            family == .other
                ? architectures.filter { $0.family == .other }.map(\.name).joined(separator: ", ")
                : familyName(family)
        }
        guard !names.isEmpty else { return nil }
        let list = names.formatted(.list(type: .and))
        guard families.contains(.appleSilicon), families.contains(.intel) else { return list }
        return String(
            localized: "Universal: \(list)",
            comment: """
            Get Info's App tab, the Processors row: an app that runs natively on both kinds of Mac, as Finder \
            calls it; %@ is the list, "Apple silicon and Intel".
            """
        )
    }

    /// The architectures' own names, "arm64, x86_64": the Processors row's tooltip.
    static func architectureNames(_ executable: AppDetails.Executable) -> String? {
        guard case let .machO(file) = executable, !file.slices.isEmpty else { return nil }
        return file.slices.map(\.architecture.name).joined(separator: ", ")
    }

    static func familyName(_ family: CPUArchitecture.Family) -> String {
        switch family {
        case .appleSilicon:
            String(
                localized: "Apple silicon",
                comment: "Get Info's App tab: Macs with Apple's own processors."
            )
        case .intel:
            String(localized: "Intel", comment: "Get Info's App tab: Macs with Intel processors.")
        case .intel32:
            String(
                localized: "32-bit Intel",
                comment: "Get Info's App tab: Intel processors in 32-bit mode, which macOS has not run since 10.15."
            )
        case .powerPC:
            String(
                localized: "PowerPC",
                comment: "Get Info's App tab: the processors of Macs before 2006."
            )
        case .other:
            ""
        }
    }

    /// "macOS 13.0 or later", or the iOS an iPhone app asks for.
    static func requirement(_ details: AppDetails) -> String? {
        if details.kind == .iPhoneAndIPad {
            return details.minimumIOS.map { version in
                String(
                    localized: "iOS \(version.description) or later",
                    comment: "Get Info's App tab, the Requires row of an iPhone app; %@ is a version, \"14.0\"."
                )
            }
        }
        return details.minimumMacOS.map { version in
            String(
                localized: "macOS \(version.description) or later",
                comment: "Get Info's App tab, the Requires row; %@ is a version, \"13.0\"."
            )
        }
    }

    /// Who signed it, as a person asks: "Apple", "Mac App Store", "Developer ID: Example Ltd".
    static func signer(_ kind: CodeSignature.Kind) -> String {
        switch kind {
        case .unsigned:
            String(
                localized: "Not signed",
                comment: "Get Info's App tab, the Signed by row: the app carries no signature."
            )
        case .adHoc:
            String(
                localized: "Ad hoc, with no developer identity",
                comment: "Get Info's App tab, the Signed by row: signed with no certificate, so no developer is named."
            )
        case .apple:
            String(
                localized: "Apple",
                comment: "Get Info's App tab, the Signed by row: Apple's own software."
            )
        case .macAppStore:
            String(
                localized: "Mac App Store",
                comment: "Get Info's App tab, the Signed by row: Apple's store name."
            )
        case .iOSAppStore:
            String(
                localized: "App Store",
                comment: "Get Info's App tab, the Signed by row: Apple's store name."
            )
        case .testFlight:
            String(
                localized: "TestFlight",
                comment: "Get Info's App tab, the Signed by row: Apple's beta service."
            )
        case let .developerID(name):
            named(name, role: String(
                localized: "Developer ID",
                comment: """
                Get Info's App tab, the Signed by row: Apple's name for a developer's certificate for apps \
                given out outside the App Store.
                """
            ))
        case let .development(name):
            named(name, role: String(
                localized: "Development build",
                comment: "Get Info's App tab, the Signed by row: a developer's own build, run only on their Macs."
            ))
        case let .distribution(name):
            named(name, role: String(
                localized: "For the App Store",
                comment: """
                Get Info's App tab, the Signed by row: a build signed to be sent to the App Store, before \
                Apple signs it.
                """
            ))
        case let .other(signer):
            signer
        }
    }

    /// "Developer ID: Example Ltd", or the role alone where the certificate gives no name.
    private static func named(_ name: String, role: String) -> String {
        name.isEmpty ? role : "\(role): \(name)"
    }

    // MARK: - Captions

    static var processorsLabel: String {
        String(
            localized: "Processors:",
            comment: "Get Info's App tab: the kinds of Mac the app runs on, \"Apple silicon\" or \"Intel\"."
        )
    }

    static var signerLabel: String {
        String(localized: "Signed by:", comment: "Get Info's App tab: who signed the app.")
    }

    static var signedLabel: String {
        String(localized: "Signed:", comment: "Get Info's App tab: when the app was signed.")
    }

    static var hardenedRuntimeLabel: String {
        String(
            localized: "Hardened runtime:",
            comment: "Get Info's App tab: whether macOS runs the app with the hardened runtime's protections."
        )
    }

    static var yesWord: String {
        String(
            localized: "Yes",
            comment: "Get Info's App tab, the Hardened runtime row: the app runs with it."
        )
    }

    static var noWord: String {
        String(
            localized: "No",
            comment: "Get Info's App tab, the Hardened runtime row: the app runs without it."
        )
    }
}
