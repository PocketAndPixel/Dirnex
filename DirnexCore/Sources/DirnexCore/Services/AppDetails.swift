import Foundation

/// What Get Info's App tab says of an app (PLAN.md §M46 ▸ Slice 9): its version, bundle id and
/// copyright from its Info.plist, the processors it runs on and the oldest macOS it runs on from its
/// executable's headers, and who signed it.
///
/// The Info.plist and the headers are read here. The signature is the Security framework's to read, and
/// the app puts what it read in ``signature``.
public struct AppDetails: Equatable, Sendable {
    public var identifier: String?
    /// The version people see, `CFBundleShortVersionString`: "26.2".
    public var version: String?
    /// The build, `CFBundleVersion`: "24578". The same as the version in 43 of the 244 apps probed.
    public var build: String?
    public var copyright: String?
    public var kind: Kind
    public var executable: Executable
    /// `LSMinimumSystemVersion`, which LaunchServices holds an app to whatever its executable says.
    public var declaredMinimumMacOS: OSVersion?
    /// An iPhone or iPad app's `MinimumOSVersion`.
    public var minimumIOS: OSVersion?
    /// Who signed it, `nil` until the app has asked the Security framework.
    public var signature: CodeSignature?

    public enum Kind: Equatable, Sendable {
        case mac
        /// An iPad app built for the Mac: 38 of the 244 apps' slices were.
        case macCatalyst
        /// An iPhone or iPad app from the App Store, run unchanged on a Mac with Apple silicon, whose
        /// bundle holds the real one in a `WrappedBundle`.
        case iPhoneAndIPad
    }

    /// What `CFBundleExecutable` names.
    public enum Executable: Equatable, Sendable {
        case machO(MachOFile)
        /// A script run by the interpreter its first line names: 4 of the 244 apps' executables were,
        /// Google Drive's shortcuts and Python's IDLE among them.
        case script(interpreter: String)
        /// No executable named, or none where it is named.
        case missing
        /// A file that is neither, or that could not be read.
        case unknown
    }

    public enum ReadError: Error, Equatable {
        /// The bundle has no Info.plist, or one that is not a dictionary.
        case noInfoPlist
    }

    /// Reads the app at `url`: an `.app` folder on this disk or a mounted share.
    public init(bundleAt url: URL) throws {
        let layout = try Self.layout(of: url)
        guard let data = try? Data(contentsOf: layout.infoPlist),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let info = plist as? [String: Any]
        else { throw ReadError.noInfoPlist }
        // With no `CFBundleExecutable`, CoreFoundation takes the bundle's own name, as macOS 27's
        // PassViewer.app relies on.
        let name = Self.text(info["CFBundleExecutable"]) ?? url.deletingPathExtension().lastPathComponent
        let executable: Executable = name.contains("/")
            ? .unknown
            : Self.readExecutable(at: layout.executables.appendingPathComponent(name))
        self.init(info: info, executable: executable, isWrapped: layout.isWrapped)
    }

    /// From an Info.plist already read, and the executable it names.
    public init(info: [String: Any], executable: Executable, isWrapped: Bool = false) {
        identifier = Self.text(info["CFBundleIdentifier"])
        version = Self.text(info["CFBundleShortVersionString"])
        build = Self.text(info["CFBundleVersion"])
        copyright = Self.text(info["NSHumanReadableCopyright"])
        declaredMinimumMacOS = Self.text(info["LSMinimumSystemVersion"]).flatMap(OSVersion.init)
        self.executable = executable
        let platforms = executable.slices.compactMap(\.platform)
        if isWrapped || platforms.contains(.iOS) {
            kind = .iPhoneAndIPad
            // The later of the two, as for a Mac app: the one iPhone app probed declared 18.0 over a
            // binary built for 15.0.
            let built = executable.slices.filter { $0.platform == .iOS }
                .compactMap(\.minimumVersion).min()
            let declared = Self.text(info["MinimumOSVersion"]).flatMap(OSVersion.init)
            minimumIOS = [declared, built].compactMap(\.self).max()
        } else {
            kind = platforms.contains(.macCatalyst) ? .macCatalyst : .mac
        }
    }

    /// The processors the app runs on, in the executable's order.
    public var architectures: [CPUArchitecture] {
        executable.slices.map(\.architecture)
    }

    /// The oldest macOS the app runs on: the later of `LSMinimumSystemVersion` and the oldest any of its
    /// macOS slices runs on. Both hold. Of the 244 apps probed, Xcode declared 26.6 over a binary built
    /// for 14.0, which LaunchServices enforces, and VLC 10.7.5 over an arm64 slice that cannot run before
    /// 11.0. A Mac Catalyst slice's minimum is an iOS version and is left out; an iPhone app has none.
    public var minimumMacOS: OSVersion? {
        guard kind != .iPhoneAndIPad else { return nil }
        let slices = executable.slices.filter { $0.platform == .macOS }.compactMap(\.minimumVersion)
        let candidates = [declaredMinimumMacOS, slices.min()].compactMap(\.self)
        return candidates.max()
    }

    // MARK: Reading

    /// Where an app keeps its Info.plist and its executable.
    private struct Layout {
        var infoPlist: URL
        var executables: URL
        var isWrapped: Bool
    }

    /// A Mac app keeps both in `Contents`; an iPhone app installed on a Mac keeps the real bundle in a
    /// folder its `WrappedBundle` link names, with both at its top, as an iPhone has it. A link that leaves
    /// the bundle is not followed.
    private static func layout(of url: URL) throws -> Layout {
        let manager = FileManager.default
        let contents = url.appendingPathComponent("Contents")
        if manager.fileExists(atPath: contents.appendingPathComponent("Info.plist").path) {
            return Layout(
                infoPlist: contents.appendingPathComponent("Info.plist"),
                executables: contents.appendingPathComponent("MacOS"),
                isWrapped: false
            )
        }
        let link = url.appendingPathComponent("WrappedBundle").path
        if let target = try? manager.destinationOfSymbolicLink(atPath: link),
           !target.hasPrefix("/"), !target.split(separator: "/").contains("..") {
            let wrapped = url.appendingPathComponent(target)
            return Layout(
                infoPlist: wrapped.appendingPathComponent("Info.plist"),
                executables: wrapped,
                isWrapped: true
            )
        }
        throw ReadError.noInfoPlist
    }

    /// What the executable at `url` is, from its first bytes and, for Mach-O, its headers.
    static func readExecutable(at url: URL) -> Executable {
        guard let source = try? FileByteSource(url: url) else {
            return FileManager.default.fileExists(atPath: url.path) ? .unknown : .missing
        }
        guard let head = try? source.read(at: 0, count: 256) else { return .unknown }
        if head.starts(with: Data("#!".utf8)) {
            let line = head.dropFirst(2).prefix { $0 != 0x0A && $0 != 0x0D }
            let interpreter = (String(bytes: line, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespaces)
            return .script(interpreter: interpreter)
        }
        return (try? MachOFile(source: source)).map(Executable.machO) ?? .unknown
    }

    /// A string with something in it: 8 of the apps probed write their version as "", which says none.
    private static func text(_ value: Any?) -> String? {
        let trimmed = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }
}

extension AppDetails.Executable {
    /// The Mach-O slices, none for a script or a file that is not there.
    public var slices: [MachOFile.Slice] {
        if case let .machO(file) = self { file.slices } else { [] }
    }
}
