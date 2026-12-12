// swift-tools-version: 6.0
import PackageDescription

// DirnexCore — the headless, testable heart of Dirnex.
//
// Rule (see PLAN.md §2): if it touches bytes, it lives here and has tests.
// The app target is a thin UI client over this package. Zero AppKit imports.
let package = Package(
    name: "DirnexCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "DirnexCore", targets: ["DirnexCore"])
    ],
    targets: [
        // The system libarchive's declarations. macOS ships the dylib and the SDK ships its link
        // stub, so this adds no dependency — it is the only way to hand libarchive a passphrase
        // that never becomes a `ps`-readable argument. See `CArchiveShim/include/shim.h` for why
        // the encrypted path departs from §2's "bsdtar over libarchive".
        .target(
            name: "CArchiveShim",
            linkerSettings: [.linkedLibrary("archive")]
        ),
        // The MPEG-4 Part 2 video decoder, built `-O` in every configuration: the app's Debug
        // build compiles the core `-Onone`, which decodes a DVD-sized picture eight times slower
        // (PLAN.md §M43 ▸ P0). A package with unsafe flags cannot be a remote dependency, and
        // DirnexCore is only ever used by path.
        .target(
            name: "MPEG4Video",
            swiftSettings: [.unsafeFlags(["-O"])]
        ),
        // The VC-1 (WMV3) video decoder, built `-O` for the same reason (PLAN.md §M44), and
        // MS-MPEG-4 v3's, which takes VC-1's codes and MPEG-4's inverse transform and scans
        // (PLAN.md §M45).
        .target(
            name: "VC1Video",
            dependencies: ["MPEG4Video"],
            swiftSettings: [.unsafeFlags(["-O"])]
        ),
        .target(
            name: "DirnexCore",
            dependencies: ["CArchiveShim", "MPEG4Video", "VC1Video"]
        ),
        .testTarget(
            name: "DirnexCoreTests",
            dependencies: ["DirnexCore", "MPEG4Video", "VC1Video"],
            // Real bytes, not a hand-built imitation: a `.DS_Store` written by the system itself
            // when files were trashed from a scratch volume. A fixture a test *constructs* would
            // only prove the reader agrees with the test's own idea of the format.
            resources: [.copy("Fixtures")]
        )
    ],
    swiftLanguageModes: [.v6]
)
