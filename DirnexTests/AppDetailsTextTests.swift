import DirnexCore
import Foundation
import Security
import Testing

@testable import Dirnex

/// The words Get Info's App tab says an app in (PLAN.md §M46 ▸ Slice 9), and the signature flags the core
/// keeps held to the Security framework's own.
@Suite("Get Info ▸ the App tab's words")
struct AppDetailsTextTests {
    private var readsEnglish: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
    }

    private let appleSilicon = CPUArchitecture(type: 0x0100_000C, subtype: 0)
    private let arm64e = CPUArchitecture(type: 0x0100_000C, subtype: 2)
    private let intel = CPUArchitecture(type: 0x0100_0007, subtype: 3)
    private let intel32 = CPUArchitecture(type: 7, subtype: 3)
    private let powerPC = CPUArchitecture(type: 18, subtype: 0)

    private func app(
        version: String? = nil,
        build: String? = nil,
        executable: AppDetails.Executable = .missing
    ) -> AppDetails {
        var info: [String: Any] = [:]
        info["CFBundleShortVersionString"] = version
        info["CFBundleVersion"] = build
        return AppDetails(info: info, executable: executable)
    }

    @Test("the core's signature flags are the Security framework's own")
    func signatureFlags() {
        #expect(CodeSignature.adHocFlag == SecCodeSignatureFlags.adhoc.rawValue)
        #expect(CodeSignature.runtimeFlag == SecCodeSignatureFlags.runtime.rawValue)
    }

    @Test("the version people read, with the build after it where that is another number")
    func versions() {
        #expect(AppDetailsText.version(app(version: "2.4.1", build: "2410")) == "2.4.1 (2410)")
        #expect(AppDetailsText.version(app(version: "2.4.1", build: "2.4.1")) == "2.4.1")
        #expect(AppDetailsText.version(app(version: "2.4.1")) == "2.4.1")
        #expect(AppDetailsText.version(app(build: "88")) == "88")
        #expect(AppDetailsText.version(app()) == nil)
    }

    @Test("processors by the kind of Mac, once each, Universal where both kinds run it natively")
    func processors() throws {
        let universal = try #require(AppDetailsText.processors([intel, appleSilicon]))
        let silicon = try #require(AppDetailsText.processors([arm64e, appleSilicon]))
        #expect(
            silicon == AppDetailsText.familyName(.appleSilicon),
            "arm64e and arm64 are one kind of Mac"
        )
        #expect(universal.contains(silicon) && universal.contains(AppDetailsText.familyName(.intel)))
        #expect(
            universal.range(of: silicon)!.lowerBound < universal.range(
                of: AppDetailsText.familyName(.intel)
            )!
                .lowerBound,
            "Apple silicon first, whatever order the slices come in"
        )
        let old = try #require(AppDetailsText.processors([powerPC, intel32]))
        #expect(!old.contains(silicon))
        #expect(AppDetailsText.processors([CPUArchitecture(type: 99, subtype: 1)]) == "cpu 99/1")
        #expect(AppDetailsText.processors([]) == nil)
        #expect(AppDetailsText.architectureNames(.machO(MachOFile(slices: [
            MachOFile.Slice(architecture: arm64e), MachOFile.Slice(architecture: intel)
        ]))) == "arm64e, x86_64")
        #expect(AppDetailsText.processors(.unknown) == nil)
        if readsEnglish {
            #expect(universal == "Universal: Apple silicon and Intel")
            #expect(old == "32-bit Intel and PowerPC")
            #expect(
                AppDetailsText.processors(.script(interpreter: "/bin/sh")) == "Any: a script run by /bin/sh"
            )
        }
    }

    @Test("an iPhone app asks for an iOS, a Mac app for a macOS")
    func requirement() {
        let phone = AppDetails(
            info: ["MinimumOSVersion": "14.0", "LSMinimumSystemVersion": "11.0"],
            executable: .missing,
            isWrapped: true
        )
        let mac = AppDetails(info: ["LSMinimumSystemVersion": "13.0"], executable: .missing)
        if readsEnglish {
            #expect(AppDetailsText.requirement(phone) == "iOS 14.0 or later")
            #expect(AppDetailsText.requirement(mac) == "macOS 13.0 or later")
        }
        #expect(AppDetailsText.requirement(phone)?.contains("14.0") == true)
        #expect(AppDetailsText.requirement(mac)?.contains("13.0") == true)
        #expect(AppDetailsText.requirement(app()) == nil)
    }

    @Test("who signed it: a developer by name, the role alone where the certificate names none")
    func signers() {
        let named = AppDetailsText.signer(.developerID("Example Ltd"))
        let bare = AppDetailsText.signer(.developerID(""))
        #expect(named.hasPrefix(bare) && named.hasSuffix("Example Ltd"))
        #expect(AppDetailsText.signer(.other("Some Certificate")) == "Some Certificate")
        let kinds: [CodeSignature.Kind] = [
            .unsigned, .adHoc, .apple, .macAppStore, .iOSAppStore, .testFlight,
            .developerID(""), .development(""), .distribution("")
        ]
        #expect(
            Set(kinds.map(AppDetailsText.signer)).count == kinds.count,
            "each kind says something of its own"
        )
        if readsEnglish {
            #expect(named == "Developer ID: Example Ltd")
            #expect(
                AppDetailsText.signer(.distribution("Example Ltd")) == "For the App Store: Example Ltd"
            )
        }
    }

    @Test("an unsigned app says only that; a signed one its team, its date and its runtime")
    func signatureRows() {
        #expect(AppDetailsText.signature(nil).isEmpty)
        let unsigned = AppDetailsText.signature(CodeSignature(identifier: nil))
        #expect(unsigned == [AppDetailsText.Field(
            label: AppDetailsText.signerLabel, value: AppDetailsText.signer(.unsigned)
        )])
        let signed = AppDetailsText.signature(CodeSignature(
            identifier: "com.example.notes",
            teamIdentifier: "ABCDE12345",
            certificateNames: ["Developer ID Application: Example Ltd (ABCDE12345)"],
            flags: CodeSignature.runtimeFlag,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000)
        ))
        #expect(signed.count == 4)
        #expect(signed.map(\.value).contains("ABCDE12345"))
        #expect(signed.last?.value == AppDetailsText.yesWord)
        let apple = AppDetailsText.signature(CodeSignature(
            identifier: "com.apple.calculator",
            certificateNames: [
                "Software Signing",
                "Apple Code Signing Certification Authority",
                "Apple Root CA"
            ],
            signingTime: Date(timeIntervalSince1970: 1_700_000_000)
        ))
        #expect(apple.map(\.label) == [AppDetailsText.signerLabel, AppDetailsText.signedLabel])
        let adHoc = AppDetailsText.signature(
            CodeSignature(identifier: "a.out", flags: CodeSignature.adHocFlag)
        )
        #expect(adHoc.map(\.value) == [AppDetailsText.signer(.adHoc), AppDetailsText.noWord])
    }
}
