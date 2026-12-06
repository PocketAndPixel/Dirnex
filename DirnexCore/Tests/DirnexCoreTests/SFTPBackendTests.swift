import Foundation
import Testing

@testable import DirnexCore

@Suite("SFTPBackend")
struct SFTPBackendTests {
    private let location = SFTPLocation(host: "example.com", port: 22, username: "jane")

    private func backend(_ transport: FakeSFTPTransport) -> SFTPBackend {
        SFTPBackend(location: location, transport: transport)
    }

    private func path(_ remote: String) -> VFSPath {
        VFSPath(backend: .sftp(location), path: remote)
    }

    @Test("reports its account as identity and is writable but Trash-less and clone-less")
    func identityAndCapabilities() {
        let sut = backend(FakeSFTPTransport())
        #expect(sut.id == .sftp(location))
        #expect(sut.capabilities == [.read, .write, .rename])
        #expect(!sut.capabilities.contains(.trash))
        #expect(!sut.capabilities.contains(.clone))
        // Writable + Trash-less → a delete degrades to a confirmed permanent delete (PLAN.md §M5).
        #expect(sut.capabilities(for: path("/home/jane")).deleteStrategy == .permanent)
    }

    @Test("lists a remote directory into FileEntry rows, dropping . and .. with child paths")
    func listsDirectory() throws {
        let transport = FakeSFTPTransport()
        transport.listings["/home/jane"] = """
        drwxr-xr-x    ? jane staff  192 Jul 13 00:09 /home/jane/.
        drwxr-xr-x    ? jane staff 3072 Jul  9 10:00 /home/jane/..
        -rw-r--r--    ? jane staff  128 Jul 13 00:09 /home/jane/notes.txt
        drwxr-xr-x    ? jane staff   64 Jul 13 00:09 /home/jane/photos
        """
        let entries = try backend(transport).listDirectory(at: path("/home/jane"))
        #expect(entries.count == 2) // . and .. filtered out

        let notes = try #require(entries.first { $0.name == "notes.txt" })
        #expect(notes.kind == .file)
        #expect(notes.byteSize == 128)
        #expect(notes.path == path("/home/jane/notes.txt"))

        let photos = try #require(entries.first { $0.name == "photos" })
        #expect(photos.isDirectory)
        #expect(photos.path == path("/home/jane/photos"))
    }

    @Test("stats a directory from its self '.' row, named for the queried path")
    func statsDirectoryFromDotRow() throws {
        let transport = FakeSFTPTransport()
        // `ls -la <dir>` returns the directory's children plus its self `.` row.
        transport.listings["/home/jane/docs"] = """
        drwxr-xr-x    ? jane staff  192 Jul 13 00:09 /home/jane/docs/.
        drwxr-xr-x    ? jane staff 3072 Jul  9 10:00 /home/jane/docs/..
        -rw-r--r--    ? jane staff   10 Jul 13 00:09 /home/jane/docs/a.txt
        """
        let entry = try backend(transport).stat(at: path("/home/jane/docs"))
        #expect(entry.name == "docs")
        #expect(entry.kind == .directory)
        #expect(entry.path == path("/home/jane/docs"))
        #expect(entry.byteSize == 192) // the '.' row's own size, not a child's
    }

    @Test("stats a file from its single row")
    func statsFileFromSingleRow() throws {
        let transport = FakeSFTPTransport()
        // `ls -la <file>` returns just the file's row (no '.'/'..').
        transport.listings["/home/jane/notes.txt"] =
            "-rw-r--r--    ? jane staff 42 Jul 13 00:09 /home/jane/notes.txt"
        let entry = try backend(transport).stat(at: path("/home/jane/notes.txt"))
        #expect(entry.name == "notes.txt")
        #expect(entry.kind == .file)
        #expect(entry.byteSize == 42)
        #expect(entry.path == path("/home/jane/notes.txt"))
    }

    @Test("a stat that parses to nothing is a not-found")
    func statEmptyIsNotFound() {
        let transport = FakeSFTPTransport()
        transport.listings["/gone"] = ""
        #expect(throws: VFSError.notFound(path("/gone"))) {
            try backend(transport).stat(at: path("/gone"))
        }
    }

    @Test("maps a transport not-found to VFSError.notFound with the queried path")
    func mapsNotFound() {
        let transport = FakeSFTPTransport()
        transport.error = .notFound
        #expect(throws: VFSError.notFound(path("/missing"))) {
            try backend(transport).listDirectory(at: path("/missing"))
        }
    }

    @Test("maps a transport permission failure to VFSError.permissionDenied")
    func mapsPermissionDenied() {
        let transport = FakeSFTPTransport()
        transport.error = .permissionDenied
        #expect(throws: VFSError.permissionDenied(path("/root"))) {
            try backend(transport).listDirectory(at: path("/root"))
        }
    }

    @Test("maps a generic transport failure to VFSError.io")
    func mapsGenericFailure() {
        let transport = FakeSFTPTransport()
        transport.error = .failure("connection reset")
        #expect(throws: VFSError.io(path: path("/x"), code: EIO)) {
            try backend(transport).listDirectory(at: path("/x"))
        }
    }

    @Test("rejects a path that belongs to another backend")
    func rejectsForeignPath() {
        let sut = backend(FakeSFTPTransport())
        #expect(throws: (any Error).self) {
            try sut.listDirectory(at: .local("/etc"))
        }
        let other = VFSPath(backend: .sftp(SFTPLocation(host: "other", username: "x")), path: "/")
        #expect(throws: (any Error).self) {
            try sut.stat(at: other)
        }
    }
}

// The write primitives, split into an extension so the suite stays under SwiftLint's
// type-body-length limit (a recurring gotcha in this project).
extension SFTPBackendTests {
    // MARK: - Writes

    @Test("createDirectory calls mkdir and maps a permission failure")
    func createsDirectory() throws {
        let transport = FakeSFTPTransport()
        try backend(transport).createDirectory(at: path("/home/jane/new"))
        #expect(transport.madeDirectories == ["/home/jane/new"])

        transport.error = .permissionDenied
        #expect(throws: VFSError.permissionDenied(path("/home/jane/nope"))) {
            try backend(transport).createDirectory(at: path("/home/jane/nope"))
        }
    }

    @Test("moveItem renames within the account")
    func movesWithinAccount() throws {
        let transport = FakeSFTPTransport()
        try backend(transport).moveItem(at: path("/home/jane/a"), to: path("/home/jane/b"))
        #expect(transport.renames.count == 1)
        #expect(transport.renames[0].0 == "/home/jane/a")
        #expect(transport.renames[0].1 == "/home/jane/b")
    }

    @Test("a cross-backend move throws EXDEV so the engine falls back to copy+delete")
    func crossBackendMoveThrowsEXDEV() {
        let transport = FakeSFTPTransport()
        #expect(throws: VFSError.io(path: path("/home/jane/a"), code: EXDEV)) {
            try backend(transport).moveItem(at: path("/home/jane/a"), to: .local("/tmp/a"))
        }
        #expect(transport.renames.isEmpty) // never attempted a remote rename
    }

    @Test("removeItem removes a file via rm, classified from its parent listing")
    func removesFile() throws {
        let transport = FakeSFTPTransport()
        transport.listings["/home/jane"] = """
        drwxr-xr-x    ? jane staff  192 Jul 13 00:09 /home/jane/.
        drwxr-xr-x    ? jane staff 3072 Jul  9 10:00 /home/jane/..
        -rw-r--r--    ? jane staff  128 Jul 13 00:09 /home/jane/notes.txt
        """
        try backend(transport).removeItem(at: path("/home/jane/notes.txt"))
        #expect(transport.removedFiles == ["/home/jane/notes.txt"])
        #expect(transport.removedDirectories.isEmpty)
    }

    @Test("removeItem empties a directory depth-first, then rmdirs it")
    func removesDirectoryRecursively() throws {
        let transport = FakeSFTPTransport()
        transport.listings["/home/jane"] = """
        drwxr-xr-x    ? jane staff  192 Jul 13 00:09 /home/jane/.
        drwxr-xr-x    ? jane staff 3072 Jul  9 10:00 /home/jane/..
        drwxr-xr-x    ? jane staff   96 Jul 13 00:09 /home/jane/target
        """
        transport.listings["/home/jane/target"] = """
        drwxr-xr-x    ? jane staff   96 Jul 13 00:09 /home/jane/target/.
        drwxr-xr-x    ? jane staff  192 Jul 13 00:09 /home/jane/target/..
        -rw-r--r--    ? jane staff   10 Jul 13 00:09 /home/jane/target/a.txt
        drwxr-xr-x    ? jane staff   64 Jul 13 00:09 /home/jane/target/sub
        """
        transport.listings["/home/jane/target/sub"] = """
        drwxr-xr-x    ? jane staff   64 Jul 13 00:09 /home/jane/target/sub/.
        drwxr-xr-x    ? jane staff   96 Jul 13 00:09 /home/jane/target/sub/..
        -rw-r--r--    ? jane staff    5 Jul 13 00:09 /home/jane/target/sub/b.txt
        """
        try backend(transport).removeItem(at: path("/home/jane/target"))
        #expect(transport.removedFiles == ["/home/jane/target/a.txt", "/home/jane/target/sub/b.txt"])
        // Children before parents: the nested dir is rmdir'd before the top one.
        #expect(transport.removedDirectories == ["/home/jane/target/sub", "/home/jane/target"])
    }

    @Test("removeItem deletes a symlink itself, never following it into a directory")
    func removesSymlinkWithoutFollowing() throws {
        let transport = FakeSFTPTransport()
        transport.listings["/home/jane"] = """
        drwxr-xr-x    ? jane staff  192 Jul 13 00:09 /home/jane/.
        drwxr-xr-x    ? jane staff 3072 Jul  9 10:00 /home/jane/..
        lrwxr-xr-x    ? jane staff    9 Jul 13 00:09 /home/jane/latest
        """
        try backend(transport).removeItem(at: path("/home/jane/latest"))
        #expect(transport.removedFiles == ["/home/jane/latest"]) // rm the link, not rmdir a target
        #expect(transport.removedDirectories.isEmpty)
    }

    @Test("copyFile downloads a remote source to a local destination and reports its bytes")
    func copyFileDownloads() throws {
        let transport = FakeSFTPTransport()
        transport.downloadBytes = 128
        var reported: Int64 = 0
        try backend(transport).copyFile(
            at: path("/home/jane/notes.txt"),
            to: .local("/tmp/notes.txt"),
            progress: { reported += $0 },
            isCancelled: { false }
        )
        #expect(transport.downloads.count == 1)
        #expect(transport.downloads[0].remote == "/home/jane/notes.txt")
        #expect(transport.downloads[0].local == "/tmp/notes.txt")
        #expect(transport.uploads.isEmpty)
        #expect(reported == 128)
    }

    @Test("copyFile uploads a local source to a remote destination and reports its bytes")
    func copyFileUploads() throws {
        let transport = FakeSFTPTransport()
        transport.uploadBytes = 64
        var reported: Int64 = 0
        try backend(transport).copyFile(
            at: .local("/tmp/report.txt"),
            to: path("/home/jane/report.txt"),
            progress: { reported += $0 },
            isCancelled: { false }
        )
        #expect(transport.uploads.count == 1)
        #expect(transport.uploads[0].local == "/tmp/report.txt")
        #expect(transport.uploads[0].remote == "/home/jane/report.txt")
        #expect(transport.downloads.isEmpty)
        #expect(reported == 64)
    }

    @Test("copyFile refuses a same-account copy the server cannot perform, staging nothing itself")
    func copyFileRemoteToRemoteUnsupported() {
        // The fake's default is a server with no `copy-data` extension, which is the state this
        // backend was in for its whole life before M25 Slice 3. It still refuses, and it still
        // refuses *without* moving bytes: the relay through this disk belongs to the caller holding
        // both ends, and a backend quietly doing it here would be a second definition of the route
        // (``RelayCopy``, ``SFTPServerSideCopyTests``).
        let transport = FakeSFTPTransport()
        #expect(throws: (any Error).self) {
            try backend(transport).copyFile(
                at: path("/home/jane/a"),
                to: path("/home/jane/b"),
                progress: { _ in },
                isCancelled: { false }
            )
        }
        #expect(transport.downloads.isEmpty && transport.uploads.isEmpty)
    }

    @Test("copyFile honors cancellation before transferring")
    func copyFileCancels() {
        let transport = FakeSFTPTransport()
        #expect(throws: CancellationError.self) {
            try backend(transport).copyFile(
                at: path("/home/jane/notes.txt"),
                to: .local("/tmp/notes.txt"),
                progress: { _ in },
                isCancelled: { true }
            )
        }
        #expect(transport.downloads.isEmpty)
    }

    @Test("createSymbolicLink recreates a link on the remote")
    func createsSymbolicLink() throws {
        let transport = FakeSFTPTransport()
        try backend(transport).createSymbolicLink(
            at: path("/home/jane/latest"),
            withDestination: "releases/1.2.0"
        )
        #expect(transport.symlinks.count == 1)
        #expect(transport.symlinks[0].link == "/home/jane/latest")
        #expect(transport.symlinks[0].target == "releases/1.2.0")
    }

    @Test("all jobs on one host share a volume identifier")
    func volumeIdentifierPerHost() {
        let sut = backend(FakeSFTPTransport())
        let one = sut.volumeIdentifier(for: path("/a"))
        let two = sut.volumeIdentifier(for: path("/b/c"))
        #expect(one != nil)
        #expect(one == two)
    }
}

// Mid-file resume (`get -a`/`put -a`), split into its own extension to keep each type body under
// SwiftLint's limit (a recurring gotcha in this project).
extension SFTPBackendTests {
    // MARK: - Resume

    /// Write a temporary local file of `bytes` zero-filled bytes and return its path, so a test can
    /// stage a "partial" (a local download-in-progress or an upload source) on real disk.
    private func makeTempFile(bytes: Int) throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("dirnex_resume_\(UUID().uuidString).bin")
        try Data(count: bytes).write(to: url)
        return url.path
    }

    @Test("copyFile resumes a download when a local partial is a proper prefix (get -a)")
    func copyFileResumesDownload() throws {
        let transport = FakeSFTPTransport()
        // Remote source is 300 bytes; a local partial of 120 already sits at the destination.
        transport.listings["/home/jane/big.bin"] =
            "-rw-r--r--    ? jane staff 300 Jul 14 00:00 /home/jane/big.bin"
        transport.downloadBytes = 300 // the total size a real `get -a` leaves on disk
        let localDest = try makeTempFile(bytes: 120)
        defer { try? FileManager.default.removeItem(atPath: localDest) }

        var reported: Int64 = 0
        try backend(transport).copyFile(
            at: path("/home/jane/big.bin"),
            to: .local(localDest),
            progress: { reported += $0 },
            isCancelled: { false }
        )
        let download = try #require(transport.downloads.first)
        #expect(download.resume) // resumed, not restarted
        #expect(reported == 180) // only the remaining 300 - 120 bytes counted
    }

    @Test("copyFile resumes a large upload when a remote partial is a proper prefix (put -a)")
    func copyFileResumesUpload() throws {
        let transport = FakeSFTPTransport()
        let partial = 1 << 20 // remote already holds a 1 MiB prefix
        transport.listings["/home/jane/big.bin"] =
            "-rw-r--r--    ? jane staff \(partial) Jul 14 00:00 /home/jane/big.bin"
        let sourceBytes = 2 << 20 // 2 MiB local source, over the resume-upload threshold
        let localSource = try makeTempFile(bytes: sourceBytes)
        defer { try? FileManager.default.removeItem(atPath: localSource) }
        transport.uploadBytes = Int64(sourceBytes)

        var reported: Int64 = 0
        try backend(transport).copyFile(
            at: .local(localSource),
            to: path("/home/jane/big.bin"),
            progress: { reported += $0 },
            isCancelled: { false }
        )
        let upload = try #require(transport.uploads.first)
        #expect(upload.resume)
        #expect(reported == Int64(sourceBytes - partial)) // only the remaining 1 MiB counted
    }

    @Test("copyFile does not resume a small upload even with a remote partial (skips the stat)")
    func copyFileSmallUploadDoesNotResume() throws {
        let transport = FakeSFTPTransport()
        // A remote partial exists, but the source is tiny — resuming isn't worth a stat round trip.
        transport.listings["/home/jane/small.bin"] =
            "-rw-r--r--    ? jane staff 10 Jul 14 00:00 /home/jane/small.bin"
        let localSource = try makeTempFile(bytes: 40)
        defer { try? FileManager.default.removeItem(atPath: localSource) }
        transport.uploadBytes = 40

        var reported: Int64 = 0
        try backend(transport).copyFile(
            at: .local(localSource),
            to: path("/home/jane/small.bin"),
            progress: { reported += $0 },
            isCancelled: { false }
        )
        let upload = try #require(transport.uploads.first)
        #expect(!upload.resume) // full re-put, not a resume
        #expect(reported == 40) // whole file counted
    }

    @Test("copyFile does not resume a fresh download (no local partial, no remote stat)")
    func copyFileFreshDownloadDoesNotResume() throws {
        let transport = FakeSFTPTransport()
        transport.downloadBytes = 128
        let localDest = FileManager.default.temporaryDirectory
            .appendingPathComponent("dirnex_fresh_\(UUID().uuidString).bin").path
        var reported: Int64 = 0
        try backend(transport).copyFile(
            at: path("/home/jane/notes.txt"),
            to: .local(localDest),
            progress: { reported += $0 },
            isCancelled: { false }
        )
        let download = try #require(transport.downloads.first)
        #expect(!download.resume)
        #expect(reported == 128)
    }
}
