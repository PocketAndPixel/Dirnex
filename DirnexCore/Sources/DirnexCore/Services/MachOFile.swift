import Foundation

/// The headers of a Mach-O executable (PLAN.md §M46 ▸ Slice 9): which processors it runs on, and for
/// each, the system and the oldest version of it the slice says it runs on.
///
/// Only the headers are read, the fat table's and each slice's load commands, so an app of a gigabyte
/// costs a few kilobytes over a share. Probed 2026-12-18 over the 244 apps on the development Mac: 182
/// carry arm64e and arm64e.x1, macOS 27's own; 29 arm64 and x86_64; 20 arm64 alone; 4 x86_64 alone.
public struct MachOFile: Equatable, Sendable {
    public var slices: [Slice]

    /// One executable inside the file: the whole of a thin file, one entry of a universal one.
    public struct Slice: Equatable, Sendable {
        public var architecture: CPUArchitecture
        /// The system the slice was built for and the oldest version of it it runs on, from
        /// `LC_BUILD_VERSION`, or for a slice built before macOS 10.14 from `LC_VERSION_MIN_MACOSX`.
        /// `nil` where it says neither.
        public var platform: Platform?
        public var minimumVersion: OSVersion?
        /// The SDK it was built against.
        public var sdkVersion: OSVersion?

        public init(
            architecture: CPUArchitecture,
            platform: Platform? = nil,
            minimumVersion: OSVersion? = nil,
            sdkVersion: OSVersion? = nil
        ) {
            self.architecture = architecture
            self.platform = platform
            self.minimumVersion = minimumVersion
            self.sdkVersion = sdkVersion
        }
    }

    /// The system a slice was built for, `LC_BUILD_VERSION`'s `platform`.
    public enum Platform: Equatable, Sendable {
        case macOS
        case iOS
        /// An iPad app built for the Mac, whose minimum version is an iOS one: 14.0 for macOS 11.
        case macCatalyst
        case other(UInt32)

        init(_ value: UInt32) {
            switch value {
            case 1: self = .macOS
            case 2: self = .iOS
            case 6: self = .macCatalyst
            default: self = .other(value)
            }
        }
    }

    public enum ReadError: Error, Equatable {
        /// The bytes are not a Mach-O file, thin or universal.
        case notMachO
        /// The file ends inside a header it announces.
        case truncated
    }

    public init(slices: [Slice]) {
        self.slices = slices
    }

    public init(source: any RandomAccessByteSource) throws {
        let head = try source.read(at: 0, count: 4096)
        guard head.count >= 8 else { throw ReadError.notMachO }
        let magic = Self.uint32(head, 0, bigEndian: true)
        let count = Int(Self.uint32(head, 4, bigEndian: true))
        // A Java class file opens with the same magic, followed by its version, 45 and up.
        if magic == 0xCAFE_BABE || magic == 0xCAFE_BABF, (1...30).contains(count) {
            let entrySize = magic == 0xCAFE_BABF ? 32 : 20
            guard head.count >= 8 + count * entrySize else { throw ReadError.truncated }
            slices = try (0..<count).map { index in
                let entry = 8 + index * entrySize
                let offset = magic == 0xCAFE_BABF
                    ? Self.uint64(head, entry + 8)
                    : UInt64(Self.uint32(head, entry + 8, bigEndian: true))
                return try Self.slice(source: source, at: offset)
            }
        } else {
            slices = try [Self.slice(source: source, at: 0)]
        }
    }

    /// The thin executable at `offset`: its processor from the header, its system from the load
    /// commands.
    private static func slice(source: any RandomAccessByteSource, at offset: UInt64) throws -> Slice {
        let header = try source.read(at: offset, count: 32)
        guard header.count >= 4 else { throw ReadError.notMachO }
        let magic = uint32(header, 0, bigEndian: true)
        let bigEndian: Bool
        let is64: Bool
        switch magic {
        case 0xFEED_FACE: (bigEndian, is64) = (true, false)
        case 0xFEED_FACF: (bigEndian, is64) = (true, true)
        case 0xCEFA_EDFE: (bigEndian, is64) = (false, false)
        case 0xCFFA_EDFE: (bigEndian, is64) = (false, true)
        default: throw ReadError.notMachO
        }
        guard header.count >= (is64 ? 32 : 28) else { throw ReadError.truncated }
        let word = { (data: Data, index: Int) in uint32(data, index, bigEndian: bigEndian) }
        var slice = Slice(
            architecture: CPUArchitecture(type: word(header, 4), subtype: word(header, 8))
        )
        let commandCount = Int(word(header, 16))
        let commandsSize = Int(word(header, 20))
        // A main executable's commands take a few kilobytes; a megabyte is a damaged header.
        guard commandsSize <= 1 << 20 else { throw ReadError.truncated }
        let commands = try source.read(
            at: offset + UInt64(is64 ? 32 : 28),
            count: commandsSize
        )
        var index = 0
        for _ in 0..<commandCount {
            guard index + 8 <= commands.count else { throw ReadError.truncated }
            let command = word(commands, index)
            let size = Int(word(commands, index + 4))
            guard size >= 8, index + size <= commands.count else { throw ReadError.truncated }
            switch command {
            case 0x32 where size >= 24: // LC_BUILD_VERSION
                slice.platform = Platform(word(commands, index + 8))
                slice.minimumVersion = OSVersion(packed: word(commands, index + 12))
                slice.sdkVersion = OSVersion(packed: word(commands, index + 16))
            case 0x24 where size >= 16 && slice.platform == nil: // LC_VERSION_MIN_MACOSX
                slice.platform = .macOS
                slice.minimumVersion = OSVersion(packed: word(commands, index + 8))
                slice.sdkVersion = OSVersion(packed: word(commands, index + 12))
            case 0x25 where size >= 16 && slice.platform == nil: // LC_VERSION_MIN_IPHONEOS
                slice.platform = .iOS
                slice.minimumVersion = OSVersion(packed: word(commands, index + 8))
                slice.sdkVersion = OSVersion(packed: word(commands, index + 12))
            default:
                break
            }
            index += size
        }
        return slice
    }

    static func uint32(_ data: Data, _ index: Int, bigEndian: Bool) -> UInt32 {
        let bytes = data.dropFirst(index).prefix(4)
        guard bytes.count == 4 else { return 0 }
        let ordered = bigEndian ? Array(bytes) : bytes.reversed()
        return ordered.reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func uint64(_ data: Data, _ index: Int) -> UInt64 {
        UInt64(uint32(data, index, bigEndian: true)) << 32
            | UInt64(uint32(data, index + 4, bigEndian: true))
    }
}

/// A processor a Mach-O slice runs on, named as `lipo` and the Security framework name it.
public struct CPUArchitecture: Equatable, Hashable, Sendable {
    public var type: UInt32
    /// Without the capability bits Mach-O keeps in its top byte.
    public var subtype: UInt32

    public init(type: UInt32, subtype: UInt32) {
        self.type = type
        self.subtype = subtype & 0x00FF_FFFF
    }

    /// The kind of Mac the slice runs on.
    public enum Family: Equatable, Sendable {
        case appleSilicon
        case intel
        /// 32-bit Intel, which no macOS since 10.15 runs.
        case intel32
        case powerPC
        case other
    }

    public var family: Family {
        switch type {
        case 0x0100_000C: .appleSilicon
        case 0x0100_0007: .intel
        case 7: .intel32
        case 18, 0x0100_0012: .powerPC
        default: .other
        }
    }

    /// "arm64e", "x86_64", or the numbers for a processor this does not know.
    public var name: String {
        switch (type, subtype) {
        case (0x0100_000C, 2): "arm64e"
        // macOS 27's own apps carry it beside arm64e; `lipo` and `codesign` both call it this.
        case (0x0100_000C, 12): "arm64e.x1"
        case (0x0100_000C, _): "arm64"
        case (0x0200_000C, _): "arm64_32"
        case (0x0100_0007, 8): "x86_64h"
        case (0x0100_0007, _): "x86_64"
        case (7, _): "i386"
        case (18, _): "ppc"
        case (0x0100_0012, _): "ppc64"
        default: "cpu \(type)/\(subtype)"
        }
    }
}

/// A system version as Mach-O and Info.plist write it: "10.13", "11.0", "26.6", "10.7.5".
public struct OSVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    /// At least two parts, the major and the minor.
    public var parts: [Int]

    public init(_ parts: [Int]) {
        var parts = parts
        while parts.count > 2, parts.last == 0 {
            parts.removeLast()
        }
        while parts.count < 2 {
            parts.append(0)
        }
        self.parts = parts
    }

    /// "10.13.0", "13" or "26.6", as Info.plist writes them; `nil` for anything that is not numbers
    /// between dots.
    public init?(_ text: String) {
        let pieces = text.trimmingCharacters(in: .whitespaces).split(
            separator: ".",
            omittingEmptySubsequences: false
        )
        let numbers = pieces.compactMap { $0.allSatisfy(\.isASCII) ? Int($0) : nil }
        guard !numbers.isEmpty, numbers.count == pieces.count, numbers.count <= 4,
              numbers.allSatisfy({ $0 >= 0 }) else { return nil }
        self.init(numbers)
    }

    /// Mach-O's `xxxx.yy.zz` in one word.
    init?(packed value: UInt32) {
        guard value != 0 else { return nil }
        self.init([Int(value >> 16), Int((value >> 8) & 0xFF), Int(value & 0xFF)])
    }

    public var description: String {
        parts.map(String.init).joined(separator: ".")
    }

    /// Parts compared in turn, a missing one counting as 0. Equal versions are written alike, since
    /// `init` drops a third part of 0, so the synthesized `==` agrees with this.
    public static func < (lhs: OSVersion, rhs: OSVersion) -> Bool {
        let count = max(lhs.parts.count, rhs.parts.count)
        let left = lhs.parts + Array(repeating: 0, count: count - lhs.parts.count)
        let right = rhs.parts + Array(repeating: 0, count: count - rhs.parts.count)
        return left.lexicographicallyPrecedes(right)
    }
}
