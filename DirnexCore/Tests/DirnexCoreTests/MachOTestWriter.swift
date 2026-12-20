import Foundation

@testable import DirnexCore

/// Mach-O headers minted for the tests (PLAN.md §M46 ▸ Slice 9): a thin file's header and load commands,
/// and a universal file's table in front of its slices, in the shapes the 244 apps on the development Mac
/// were read in. No code follows the headers, since nothing reads past them.
enum MachOTestWriter {
    /// A slice to mint: its processor, and its `LC_BUILD_VERSION` or, where `versionMin` is set, the
    /// older `LC_VERSION_MIN_MACOSX`.
    struct Slice {
        var type: UInt32
        var subtype: UInt32
        var platform: UInt32 = 1
        var minimum: String = "11.0"
        var sdk: String = "26.0"
        var versionMin = false
        var bigEndian = false
        var is64 = true
    }

    static let arm64 = Slice(type: 0x0100_000C, subtype: 0)
    static let arm64e = Slice(type: 0x0100_000C, subtype: 0x8000_0002)
    static let intel64 = Slice(type: 0x0100_0007, subtype: 3, minimum: "10.9", versionMin: true)

    /// One thin executable.
    static func thin(_ slice: Slice) -> Data {
        var commands = Data()
        // An LC_UUID first, so the reader has to step over a command it does not read.
        commands += word(0x1B, slice.bigEndian) + word(24, slice.bigEndian) + Data(count: 16)
        if slice.versionMin {
            commands += word(0x24, slice.bigEndian) + word(16, slice.bigEndian)
            commands += word(packed(slice.minimum), slice.bigEndian)
            commands += word(packed(slice.sdk), slice.bigEndian)
        } else {
            commands += word(0x32, slice.bigEndian) + word(24, slice.bigEndian)
            commands += word(slice.platform, slice.bigEndian)
            commands += word(packed(slice.minimum), slice.bigEndian)
            commands += word(packed(slice.sdk), slice.bigEndian) + word(0, slice.bigEndian)
        }
        let magic: UInt32 = slice.is64 ? 0xFEED_FACF : 0xFEED_FACE
        var header = word(magic, slice.bigEndian) + word(slice.type, slice.bigEndian)
        header += word(slice.subtype, slice.bigEndian) + word(2, slice.bigEndian) // MH_EXECUTE
        header += word(2, slice.bigEndian) + word(UInt32(commands.count), slice.bigEndian)
        header += word(0x0020_0085, slice.bigEndian)
        if slice.is64 { header += word(0, slice.bigEndian) }
        return header + commands
    }

    /// A universal file of `slices`, each at a 4 KB boundary as `lipo` aligns them, with a 64-bit
    /// table where `wide`.
    static func universal(_ slices: [Slice], wide: Bool = false) -> Data {
        let bodies = slices.map(thin)
        var table = word(wide ? 0xCAFE_BABF : 0xCAFE_BABE, true) + word(UInt32(slices.count), true)
        var offset = 4096
        var file = Data()
        for (slice, body) in zip(slices, bodies) {
            table += word(slice.type, true) + word(slice.subtype, true)
            if wide {
                table += word(0, true) + word(UInt32(offset), true)
                table += word(0, true) + word(UInt32(body.count), true)
                table += word(12, true) + word(0, true)
            } else {
                table += word(UInt32(offset), true) + word(UInt32(body.count), true) + word(12, true)
            }
            offset += 4096
        }
        file += table + Data(count: 4096 - table.count)
        for body in bodies {
            file += body + Data(count: 4096 - body.count)
        }
        return file
    }

    private static func word(_ value: UInt32, _ bigEndian: Bool) -> Data {
        let bytes = [
            UInt8(value >> 24),
            UInt8(value >> 16 & 0xFF),
            UInt8(value >> 8 & 0xFF),
            UInt8(value & 0xFF)
        ]
        return Data(bigEndian ? bytes : bytes.reversed())
    }

    /// "10.7.5" as Mach-O packs it.
    private static func packed(_ version: String) -> UInt32 {
        let parts = version.split(separator: ".").compactMap { UInt32($0) } + [0, 0]
        return parts[0] << 16 | parts[1] << 8 | parts[2]
    }
}
