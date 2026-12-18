import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Get Info's App tab (PLAN.md §M46 ▸ Slice 9) over an app macOS ships, whose signature is Apple's, and
/// over a bundle made for each test, unsigned and then signed ad hoc with `codesign`.
@Suite("Get Info ▸ the App tab over real apps")
@MainActor
struct AppTabTests {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "AppTab-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A bundle whose program is a shell script, and its Info.plist where `info` is given.
    private func bundle(in folder: URL, info: [String: Any]?) throws -> URL {
        let app = folder.appending(path: "Tool.app")
        let programs = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        let program = programs.appending(path: "Tool")
        try Data("#!/bin/sh\necho harbour\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        if let info {
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: app.appending(path: "Contents/Info.plist"))
        }
        return app
    }

    private func fields(of controller: AttributesController) async throws -> [AppDetailsText.Field] {
        _ = controller.view
        for _ in 0..<300 where controller.appFields == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(controller.appFields)
    }

    private func value(_ label: String, in fields: [AppDetailsText.Field]) -> String? {
        fields.first { $0.label == label }?.value
    }

    private var tabTitle: String {
        String(
            localized: "App",
            comment: "Get Info: the tab with an app's version, processors, requirements and signature."
        )
    }

    // MARK: - The tab

    @Test(
        "an app macOS ships gets an App tab, last: its bundle id, what it runs on, and Apple's signature"
    )
    func systemApp() async throws {
        let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        let controller = try InfoPanelProbe.controller(for: calculator)
        let tabs = try InfoPanelProbe.tabView(of: controller)
        #expect(tabs.numberOfTabViewItems == 5)
        #expect(tabs.tabViewItems.last?.label == tabTitle)
        #expect(controller.offersAppTab && !controller.offersPDFTab)

        let fields = try await fields(of: controller)
        let values = fields.map(\.value)
        #expect(values.contains("com.apple.calculator"))
        #expect(value(AppDetailsText.signerLabel, in: fields) == AppDetailsText.signer(.apple))
        #expect(
            !fields.contains { $0.label == AppDetailsText.hardenedRuntimeLabel },
            "Apple's platform binaries carry no runtime flag, and are not weaker for it"
        )
        #expect(value(AppDetailsText.processorsLabel, in: fields) != nil)
        #expect(values.contains { $0.contains("macOS ") }, "it asks for a macOS")

        // The processors' tooltip names the architectures.
        let container = try #require(tabs.tabViewItems.last?.view)
        let processors = try #require(value(AppDetailsText.processorsLabel, in: fields))
        let field = InfoPanelProbe.views(in: container)
            .compactMap { $0 as? NSTextField }
            .first { $0.stringValue == processors }
        #expect(field?.toolTip?.contains("arm64") == true)
    }

    @Test("a bundle made here: a script, unsigned, then signed ad hoc with no runtime")
    func mintedBundle() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try bundle(in: folder, info: [
            "CFBundleIdentifier": "com.example.tool",
            "CFBundleExecutable": "Tool",
            "CFBundleShortVersionString": "1.2",
            "CFBundleVersion": "34",
            "LSMinimumSystemVersion": "13.0"
        ])

        let unsigned = try await fields(of: InfoPanelProbe.controller(for: app))
        #expect(unsigned.map(\.value).prefix(2) == ["1.2 (34)", "com.example.tool"])
        #expect(value(AppDetailsText.processorsLabel, in: unsigned) == String(
            localized: "Any: a script run by \("/bin/sh")",
            comment: "Get Info's App tab, the Processors row: the app is a script; %@ runs it, \"/bin/sh\"."
        ))
        #expect(value(AppDetailsText.processorsLabel, in: unsigned) == AppDetailsText.processors(
            .script(interpreter: "/bin/sh")
        ))
        #expect(unsigned.last == AppDetailsText.Field(
            label: AppDetailsText.signerLabel, value: AppDetailsText.signer(.unsigned)
        ), "nothing more is said of a signature there is not")

        let codesign = Process()
        codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        codesign.arguments = ["--sign", "-", app.path]
        try codesign.run()
        codesign.waitUntilExit()
        try #require(codesign.terminationStatus == 0)

        let signed = try await fields(of: InfoPanelProbe.controller(for: app))
        #expect(
            Array(signed.map(\.value).suffix(2)) == [
                AppDetailsText.signer(.adHoc),
                AppDetailsText.noWord
            ]
        )
    }

    @Test("a bundle with no Info.plist it can read says so in the tab")
    func noInfoPlist() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try bundle(in: folder, info: nil)

        let controller = try InfoPanelProbe.controller(for: app)
        let tabs = try InfoPanelProbe.tabView(of: controller)
        #expect(tabs.numberOfTabViewItems == 5)
        let container = try #require(tabs.tabViewItems.last?.view)
        let failure = String(
            localized: "Couldn’t read this app. Its Info.plist is missing or damaged.",
            comment: "Get Info's App tab, when the bundle has no Info.plist it can read."
        )
        for _ in 0..<200 where !InfoPanelProbe.texts(in: container).contains(failure) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(InfoPanelProbe.texts(in: container).contains(failure))
        #expect(controller.appFields == nil)
    }

    @Test(
        "anything else keeps four tabs: a file named like an app, a link to one, a folder of another name"
    )
    func noAppTab() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = try bundle(in: folder, info: ["CFBundleExecutable": "Tool"])
        let file = folder.appending(path: "Notes.app")
        try Data("not an app".utf8).write(to: file)
        let link = folder.appending(path: "Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        let other = folder.appending(path: "Tool.bundle")
        try FileManager.default.copyItem(at: app, to: other)

        for url in [file, link, other] {
            let controller = try InfoPanelProbe.controller(for: url)
            #expect(
                try InfoPanelProbe.tabView(of: controller).numberOfTabViewItems == 4,
                "\(url.lastPathComponent)"
            )
            #expect(!controller.offersAppTab)
        }
    }
}
