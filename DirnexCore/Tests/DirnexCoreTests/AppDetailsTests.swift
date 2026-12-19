import Foundation
import Testing

@testable import DirnexCore

/// Get Info's app details as the core reads them (PLAN.md §M46 ▸ Slice 9): a bundle's Info.plist and its
/// executable's Mach-O headers, minted by `MachOTestWriter`, and who signed it, from values made by hand
/// in the shapes the Security framework gave for the 244 apps on the development Mac on 2026-12-18. The
/// reading was also run over those apps, and named the same processors as the Security framework in
/// every one with a Mach-O executable.
@Suite("App details")
struct AppDetailsTests {
    // MARK: - Mach-O

    @Test(
        "a thin arm64e file: the capability bits dropped from its subtype, its system and versions read"
    )
    func thin() throws {
        let file = try MachOFile(
            source: DataByteSource(MachOTestWriter.thin(MachOTestWriter.arm64e))
        )
        let slice = try #require(file.slices.first)
        #expect(file.slices.count == 1)
        #expect(slice.architecture.name == "arm64e" && slice.architecture.family == .appleSilicon)
        #expect(slice.platform == .macOS)
        #expect(slice.minimumVersion == OSVersion("11.0") && slice.sdkVersion == OSVersion("26.0"))
    }

    @Test(
        "a universal file, 32- and 64-bit tables: each slice at its offset, an old one's LC_VERSION_MIN"
    )
    func universal() throws {
        for wide in [false, true] {
            let data = MachOTestWriter.universal(
                [MachOTestWriter.intel64, MachOTestWriter.arm64],
                wide: wide
            )
            let file = try MachOFile(source: DataByteSource(data))
            #expect(file.slices.map(\.architecture.name) == ["x86_64", "arm64"])
            #expect(file.slices.map(\.minimumVersion) == [OSVersion("10.9"), OSVersion("11.0")])
            #expect(file.slices.map(\.platform) == [.macOS, .macOS])
        }
    }

    @Test("names: macOS 27's arm64e.x1, Haswell's x86_64h, 32-bit Intel, PowerPC in big-endian")
    func names() throws {
        let x1 = MachOTestWriter.Slice(type: 0x0100_000C, subtype: 0x8000_000C)
        let haswell = MachOTestWriter.Slice(type: 0x0100_0007, subtype: 8)
        let intel32 = MachOTestWriter.Slice(type: 7, subtype: 3, is64: false)
        let powerPC = MachOTestWriter.Slice(
            type: 18, subtype: 0, minimum: "10.4", versionMin: true, bigEndian: true, is64: false
        )
        let data = MachOTestWriter.universal([x1, haswell, intel32, powerPC])
        let slices = try MachOFile(source: DataByteSource(data)).slices
        #expect(slices.map(\.architecture.name) == ["arm64e.x1", "x86_64h", "i386", "ppc"])
        #expect(slices.map(\.architecture.family) == [.appleSilicon, .intel, .intel32, .powerPC])
        #expect(slices[3].minimumVersion == OSVersion("10.4"), "read in the slice's own byte order")
    }

    @Test("not Mach-O: a Java class file's same magic, a text file, and a header cut short")
    func notMachO() {
        var java = Data([0xCA, 0xFE, 0xBA, 0xBE, 0x00, 0x00, 0x00, 0x34])
        java += Data(count: 64)
        #expect(throws: MachOFile.ReadError.notMachO) { try MachOFile(source: DataByteSource(java)) }
        #expect(throws: MachOFile.ReadError.notMachO) {
            try MachOFile(source: DataByteSource(Data("#!/bin/sh\necho hi\n".utf8)))
        }
        let cut = MachOTestWriter.thin(MachOTestWriter.arm64).prefix(40)
        #expect(throws: MachOFile.ReadError.truncated) { try MachOFile(source: DataByteSource(cut)) }
    }

    @Test("versions: a third part of 0 dropped, at least two kept, compared part by part")
    func versions() {
        #expect(OSVersion("10.13.0")?.description == "10.13")
        #expect(OSVersion("13")?.description == "13.0")
        #expect(OSVersion("10.7.5")?.description == "10.7.5")
        #expect(OSVersion("13") == OSVersion("13.0.0"))
        #expect(OSVersion("10.9")! < OSVersion("10.13")!, "numbers, not text")
        #expect(OSVersion("") == nil && OSVersion("0.4.26+4") == nil && OSVersion("11..2") == nil)
    }

    // MARK: - Bundles

    @Test("a Mac app: its Info.plist, its processors, and the later of the two minimums")
    func macApp() throws {
        let bundle = try TemporaryBundle(info: [
            "CFBundleIdentifier": "com.example.Viewer", "CFBundleShortVersionString": "2.4.1",
            "CFBundleVersion": "2410", "CFBundleExecutable": "Viewer",
            "LSMinimumSystemVersion": "10.13.0", "NSHumanReadableCopyright": "© 2026 Example Ltd."
        ])
        try bundle.writeExecutable(
            "Viewer", MachOTestWriter.universal([MachOTestWriter.intel64, MachOTestWriter.arm64])
        )
        let details = try AppDetails(bundleAt: bundle.url)
        #expect(details.identifier == "com.example.Viewer")
        #expect(details.version == "2.4.1" && details.build == "2410")
        #expect(details.copyright == "© 2026 Example Ltd.")
        #expect(details.kind == .mac)
        #expect(details.executable.slices.map(\.architecture.name) == ["x86_64", "arm64"])
        #expect(details.minimumMacOS == OSVersion("10.13"), "Intel's 10.9 is older than declared")
        #expect(details.signature == nil, "the app's to read")
    }

    @Test(
        "the minimum where the binary is later, where it is earlier, and where nothing is declared"
    )
    func minimum() {
        let arm64Only = AppDetails.Executable.machO(MachOFile(slices: [
            MachOFile.Slice(
                architecture: CPUArchitecture(type: 0x0100_000C, subtype: 0),
                platform: .macOS,
                minimumVersion: OSVersion("11.0")
            )
        ]))
        let vlc = AppDetails(info: ["LSMinimumSystemVersion": "10.7.5"], executable: arm64Only)
        #expect(vlc.minimumMacOS == OSVersion("11.0"), "an arm64 slice cannot run before 11")
        let xcode = AppDetails(info: ["LSMinimumSystemVersion": "26.6"], executable: arm64Only)
        #expect(xcode.minimumMacOS == OSVersion("26.6"), "LaunchServices holds it to the declared")
        #expect(AppDetails(info: [:], executable: arm64Only).minimumMacOS == OSVersion("11.0"))
        let script = AppDetails(info: [:], executable: .script(interpreter: "/bin/sh"))
        #expect(script.minimumMacOS == nil && script.executable.slices.isEmpty)
    }

    @Test("no CFBundleExecutable: the bundle's own name, as PassViewer.app has it")
    func executableByBundleName() throws {
        let bundle = try TemporaryBundle(
            name: "PassViewer.app",
            info: ["LSMinimumSystemVersion": "27.2"]
        )
        try bundle.writeExecutable("PassViewer", MachOTestWriter.thin(MachOTestWriter.arm64e))
        let details = try AppDetails(bundleAt: bundle.url)
        #expect(details.executable.slices.map(\.architecture.name) == ["arm64e"])
    }

    @Test(
        "a script for an executable, a missing one, an empty version, and a bundle with no Info.plist"
    )
    func oddBundles() throws {
        let script = try TemporaryBundle(info: [
            "CFBundleExecutable": "launcher", "CFBundleShortVersionString": " "
        ])
        try script.writeExecutable("launcher", Data("#!/usr/bin/env bash \nexec open -a x\n".utf8))
        let scripted = try AppDetails(bundleAt: script.url)
        #expect(scripted.executable == .script(interpreter: "/usr/bin/env bash"))
        #expect(scripted.version == nil, "8 of the apps probed wrote \"\"")

        let missing = try TemporaryBundle(info: ["CFBundleExecutable": "Gone"])
        #expect(try AppDetails(bundleAt: missing.url).executable == .missing)

        let empty = try TemporaryBundle(info: nil)
        #expect(throws: AppDetails.ReadError.noInfoPlist) { try AppDetails(bundleAt: empty.url) }
    }

    @Test("a Mac Catalyst app: its minimum is the declared one, the slices' being iOS versions")
    func catalyst() {
        let slice = MachOFile.Slice(
            architecture: CPUArchitecture(type: 0x0100_000C, subtype: 0),
            platform: .macCatalyst,
            minimumVersion: OSVersion("14.0")
        )
        let details = AppDetails(
            info: ["LSMinimumSystemVersion": "11.0"],
            executable: .machO(MachOFile(slices: [slice]))
        )
        #expect(details.kind == .macCatalyst && details.minimumMacOS == OSVersion("11.0"))
    }

    @Test("an iPhone app in its WrappedBundle, and a link that would leave the bundle")
    func wrapped() throws {
        let bundle = try TemporaryBundle(info: nil)
        let inner = bundle.url.appendingPathComponent("Wrapper/Notes2Go.app")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try plist([
            "CFBundleIdentifier": "com.example.notes2go", "CFBundleExecutable": "Notes2Go",
            "CFBundleShortVersionString": "5.0", "MinimumOSVersion": "18.0"
        ]).write(to: inner.appendingPathComponent("Info.plist"))
        let iOS = MachOTestWriter.Slice(type: 0x0100_000C, subtype: 0, platform: 2, minimum: "15.0")
        try MachOTestWriter.thin(iOS).write(to: inner.appendingPathComponent("Notes2Go"))
        try FileManager.default.createSymbolicLink(
            atPath: bundle.url.appendingPathComponent("WrappedBundle").path,
            withDestinationPath: "Wrapper/Notes2Go.app"
        )
        let details = try AppDetails(bundleAt: bundle.url)
        #expect(details.kind == .iPhoneAndIPad && details.identifier == "com.example.notes2go")
        #expect(details.minimumIOS == OSVersion("18.0") && details.minimumMacOS == nil)
        #expect(details.executable.slices.map(\.architecture.name) == ["arm64"])

        let escaping = try TemporaryBundle(info: nil)
        try FileManager.default.createSymbolicLink(
            atPath: escaping.url.appendingPathComponent("WrappedBundle").path,
            // To the first bundle's real one, so only the guard stops the read.
            withDestinationPath: "../../\(bundle.root.lastPathComponent)/Viewer.app/Wrapper/Notes2Go.app"
        )
        #expect(throws: AppDetails.ReadError.noInfoPlist) { try AppDetails(bundleAt: escaping.url) }
    }

    // MARK: - Signatures

    @Test(
        "who signed it, by the signer's certificate, in each kind the 244 apps came in and a few more"
    )
    func signers() {
        let chain = ["Developer ID Certification Authority", "Apple Root CA"]
        let kinds: [(String, CodeSignature.Kind)] = [
            ("macOS Software Signing", .apple),
            ("Software Signing", .apple),
            ("Apple Mac OS Application Signing", .macAppStore),
            ("Apple iPhone OS Application Signing", .iOSAppStore),
            ("TestFlight Beta Distribution", .testFlight),
            ("Developer ID Application: Example Ltd (ABCDE12345)", .developerID("Example Ltd")),
            (
                "Developer ID Application: Jane Q. Doe (Home) (ABCDE12345)",
                .developerID("Jane Q. Doe (Home)")
            ),
            ("Apple Development: jane@example.com (K1L2M3N4P5)", .development("jane@example.com")),
            ("Mac Developer: Jane Doe (K1L2M3N4P5)", .development("Jane Doe")),
            ("Apple Distribution: Example Ltd (ABCDE12345)", .distribution("Example Ltd")),
            (
                "3rd Party Mac Developer Application: Example Ltd (ABCDE12345)",
                .distribution("Example Ltd")
            ),
            ("Example Internal Signing", .other("Example Internal Signing"))
        ]
        for (signer, kind) in kinds {
            let signature = CodeSignature(
                identifier: "com.example.app",
                certificateNames: [signer] + chain
            )
            #expect(signature.kind == kind, "\(signer)")
        }
    }

    @Test(
        "unsigned, ad hoc by its flag or for want of a certificate, the hardened runtime, and the date"
    )
    func flags() {
        #expect(CodeSignature(identifier: nil).kind == .unsigned)
        let linkerSigned = CodeSignature(identifier: "Automator Application Stub", flags: 0x2_0002)
        #expect(linkerSigned.kind == .adHoc && !linkerSigned.hasHardenedRuntime)
        let chromeApp = CodeSignature(identifier: "com.example.webapp", flags: 0x1_0A02)
        #expect(chromeApp.kind == .adHoc && chromeApp.hasHardenedRuntime)
        #expect(CodeSignature(identifier: "com.example.app").kind == .adHoc, "no certificate")
        let stamped = CodeSignature(
            identifier: "com.example.app",
            certificateNames: ["Developer ID Application: Example Ltd (ABCDE12345)"],
            flags: 0x1_0000,
            timestamp: Date(timeIntervalSince1970: 2_000),
            signingTime: Date(timeIntervalSince1970: 1_000)
        )
        #expect(stamped.hasHardenedRuntime && stamped.date == Date(timeIntervalSince1970: 2_000))
        let clock = CodeSignature(identifier: "x", signingTime: Date(timeIntervalSince1970: 1_000))
        #expect(clock.date == Date(timeIntervalSince1970: 1_000))
    }
}

/// An `.app` folder in a temporary directory, removed when the test lets go of it.
private final class TemporaryBundle {
    let root: URL
    let url: URL

    init(name: String = "Viewer.app", info: [String: Any]?) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        url = root.appendingPathComponent(name)
        let contents = url.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        if let info {
            try plist(info).write(to: url.appendingPathComponent("Contents/Info.plist"))
        } else {
            try FileManager.default.removeItem(at: url.appendingPathComponent("Contents"))
        }
    }

    func writeExecutable(_ name: String, _ data: Data) throws {
        try data.write(to: url.appendingPathComponent("Contents/MacOS/\(name)"))
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }
}

private func plist(_ info: [String: Any]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
}
