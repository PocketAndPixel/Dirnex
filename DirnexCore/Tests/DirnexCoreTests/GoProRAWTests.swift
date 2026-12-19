import Foundation
import Testing

@testable import DirnexCore

/// The pure half of GoPro RAW support: which files are offered to the helper, what it is asked, and
/// what its exit meant (PLAN.md §2 — the spawn itself lives in the app).
@Suite("GoPro RAW")
struct GoProRAWTests {
    // MARK: - Naming

    @Test("the extension is matched however the camera spelled it")
    func nameIsCaseInsensitive() {
        // GoPro writes `.GPR`; a copy made on another machine may not have kept the case.
        #expect(GoProRAW.namesGoProRAW("GOPR4581.GPR"))
        #expect(GoProRAW.namesGoProRAW("GOPR4581.gpr"))
        #expect(GoProRAW.namesGoProRAW("GOPR4581.Gpr"))
    }

    @Test("a name that merely contains the letters is not a GoPro RAW")
    func nameIsNotASubstringMatch() {
        #expect(!GoProRAW.namesGoProRAW("gpr"))
        #expect(!GoProRAW.namesGoProRAW("GOPR4581.GPR.txt"))
        #expect(!GoProRAW.namesGoProRAW("report.gprx"))
        #expect(!GoProRAW.namesGoProRAW("GOPR4581.JPG"))
    }

    // MARK: - Header

    /// The bytes these fixtures carry are the ones the real files open with: measured 2026-09-20,
    /// both HERO7 fixtures begin `49 49 2A 00`.
    @Test("a TIFF header in either byte order is a container we can offer the helper")
    func headerAcceptsBothByteOrders() {
        #expect(GoProRAW.hasContainerHeader(Data([0x49, 0x49, 0x2A, 0x00, 0x08, 0x00])))
        #expect(GoProRAW.hasContainerHeader(Data([0x4D, 0x4D, 0x00, 0x2A, 0x00, 0x08])))
    }

    @Test("anything else keeps whatever Quick Look does with it")
    func headerRefusesOtherFormats() {
        // `.gpr` is not GoPro's alone, and a file that is not a DNG container must not be handed to
        // a decoder that aborts on input it dislikes.
        #expect(!GoProRAW.hasContainerHeader(Data([0xFF, 0xD8, 0xFF, 0xE0]))) // JPEG
        #expect(!GoProRAW.hasContainerHeader(Data("G04*".utf8))) // Gerber-ish text
        #expect(!GoProRAW.hasContainerHeader(Data([0x49, 0x49, 0x2B, 0x00]))) // BigTIFF, not DNG
    }

    @Test("a file too short to carry a header is refused rather than read past")
    func headerRefusesShortFiles() {
        #expect(!GoProRAW.hasContainerHeader(Data()))
        #expect(!GoProRAW.hasContainerHeader(Data([0x49, 0x49, 0x2A])))
    }

    // MARK: - A file on disk

    /// What a HERO7 file opens with, then bytes of no account.
    private static let goProHead = Data([0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00, 0x12, 0x00])

    @Test(
        "a file named as one that opens with a DNG's header is a GoPro RAW, and so is a link to one"
    )
    func fileOnDiskIsAGoProRAW() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        try Self.goProHead.write(to: URL(fileURLWithPath: tree.path("GOPR0001.GPR")))
        try Self.goProHead.write(to: URL(fileURLWithPath: tree.path("lower.gpr")))
        try tree.symlink("link.GPR", to: tree.path("GOPR0001.GPR"))

        #expect(GoProRAW.isGoProRAW(fileAt: URL(fileURLWithPath: tree.path("GOPR0001.GPR"))))
        #expect(GoProRAW.isGoProRAW(fileAt: URL(fileURLWithPath: tree.path("lower.gpr"))))
        #expect(GoProRAW.isGoProRAW(fileAt: URL(fileURLWithPath: tree.path("link.GPR"))))
    }

    /// The narrowness half: each of these differs from the file above in one thing only.
    @Test(
        "a Gerber file, a TIFF named otherwise, a short or empty file, a folder and nothing are not"
    )
    func otherFilesAreNot() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        _ = try tree.writeFile("board.gpr", contents: "G04 Gerber layer*\nX0Y0D02*\n")
        try Self.goProHead.write(to: URL(fileURLWithPath: tree.path("GOPR0002.TIF")))
        try Self.goProHead.prefix(3).write(to: URL(fileURLWithPath: tree.path("short.GPR")))
        _ = try tree.writeFile("empty.GPR")
        _ = try tree.makeDir("folder.GPR")

        for name in [
            "board.gpr",
            "GOPR0002.TIF",
            "short.GPR",
            "empty.GPR",
            "folder.GPR",
            "missing.GPR"
        ] {
            #expect(!GoProRAW.isGoProRAW(fileAt: URL(fileURLWithPath: tree.path(name))), "\(name)")
        }
    }

    /// A folder fails at the read whether or not the file's type is asked first, so it pins nothing; a
    /// named pipe is what the question is for. Opened, it would wait for a writer, and the cursor passing
    /// over its row would hang Quick View. If the answer does not come in time, the test opens the pipe
    /// for writing until the read lets go, so a failure ends rather than hangs the run.
    ///
    /// The question runs on a thread of its own, and the time is counted from when it starts. Asked on
    /// a global queue, it waited 10 s for a thread in the full suite and failed with the check in place.
    @Test("a named pipe called .GPR is refused without being opened")
    func namedPipeIsNotOpened() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = tree.path("pipe.GPR")
        try #require(mkfifo(path, 0o600) == 0)

        final class Answer: @unchecked Sendable {
            var isGoProRAW: Bool?
        }
        let answer = Answer()
        let started = DispatchSemaphore(value: 0)
        let answered = DispatchSemaphore(value: 0)
        Thread {
            started.signal()
            answer.isGoProRAW = GoProRAW.isGoProRAW(fileAt: URL(fileURLWithPath: path))
            answered.signal()
        }.start()
        started.wait()
        let inTime = answered.wait(timeout: .now() + 5) == .success
        if !inTime {
            // The writer can open only once the reader is waiting, so keep trying until it lets go.
            while answered.wait(timeout: .now() + 0.1) == .timedOut {
                let writer = open(path, O_WRONLY | O_NONBLOCK)
                if writer >= 0 { close(writer) }
            }
        }
        #expect(inTime, "it waited for a writer")
        #expect(answer.isGoProRAW == false)
    }

    // MARK: - Arguments

    @Test("the helper is asked for a DNG, which is the only full-resolution output it has")
    func argumentsRequestTheInputAndOutput() {
        let arguments = GoProRAW.conversionArguments(
            inputPath: "/in/GOPR.GPR",
            outputPath: "/out/x.dng"
        )

        #expect(arguments == ["-i", "/in/GOPR.GPR", "-o", "/out/x.dng"])
    }

    /// The narrowness half of the argument test: nothing may reach the helper that selects a
    /// *reduced* output. `-r` is the flag that does, and `-r 1:1` is the one that exits 0 having
    /// written an 11-byte file — so a caller that grew a resolution argument would get a preview
    /// that silently became empty rather than one that failed.
    @Test("no resolution flag is passed, so the output cannot be a downsampled preview")
    func argumentsCarryNoResolutionFlag() {
        let arguments = GoProRAW.conversionArguments(
            inputPath: "/in/a.GPR",
            outputPath: "/out/b.dng"
        )

        #expect(!arguments.contains("-r"))
        #expect(!arguments.contains { $0.contains(":") })
    }

    @Test("a path is passed as one argument, so spaces and non-ASCII need no quoting")
    func argumentsPassPathsWhole() {
        let input = "/Volumes/My Card/DCIM/Панорама.GPR"
        let arguments = GoProRAW.conversionArguments(inputPath: input, outputPath: "/tmp/o.dng")

        #expect(arguments.contains(input))
    }

    // MARK: - Outcome

    @Test("a clean exit is a conversion")
    func cleanExitConverts() {
        #expect(GoProRAW.outcome(exitCode: 0, wasSignalled: false) == .converted)
    }

    @Test("the refusal the helper reports for a file it will not read is not a crash")
    func nonZeroExitIsARefusal() {
        // Measured: 255 for a missing input and for a JPEG handed in as one.
        #expect(GoProRAW.outcome(exitCode: 255, wasSignalled: false) == .refused)
        #expect(GoProRAW.outcome(exitCode: 1, wasSignalled: false) == .refused)
    }

    /// The case the separate process exists for. A truncated GPR aborts the decoder, and a signalled
    /// death must never be read as an ordinary refusal — it is the evidence that the codec cannot be
    /// trusted in-process.
    @Test("a signalled death is a crash, whatever exit code came with it")
    func signalledExitIsACrash() {
        #expect(GoProRAW.outcome(exitCode: 134, wasSignalled: true) == .crashed)
        #expect(GoProRAW.outcome(exitCode: 0, wasSignalled: true) == .crashed)
    }
}
