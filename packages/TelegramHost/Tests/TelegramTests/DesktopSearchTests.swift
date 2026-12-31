import Foundation
import XCTest
#if os(Linux)
import LinuxPortal
import LinuxServices
import LoomDesktop
@_spi(LoomTools) import LoomUI
import PlatformServices
import TelegramStart
#endif

final class DesktopSearchTests: FolderTestCase {
    private static let search = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Tests/search").standardizedFileURL

    override func setUpWithError() throws {
        #if !os(Linux)
        throw XCTSkip("the search of the Linux desktop")
        #endif
        try super.setUpWithError()
    }

    private func which(_ name: String) -> String? {
        ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func run(_ mode: String, test: String) throws -> (status: Int32, output: String) {
        try XCTSkipUnless(which("dbus-run-session") != nil && which("python3") != nil, "dbus-run-session and python3 are not installed")
        try XCTSkipUnless(["DISPLAY", "WAYLAND_DISPLAY"].contains { ProcessInfo.processInfo.environment[$0]?.isEmpty == false }, "needs a live display")
        let session = which("dbus-run-session")!, python = which("python3")!
        let check = Process(), probe = Process()
        probe.executableURL = URL(fileURLWithPath: python)
        probe.arguments = ["-c", "import dbus"]
        probe.standardError = FileHandle.nullDevice
        try probe.run()
        probe.waitUntilExit()
        try XCTSkipIf(probe.terminationStatus != 0, "python3-dbus is not installed")
        let output = Pipe(), marker = folder.appendingPathComponent(mode)
        check.executableURL = URL(fileURLWithPath: session)
        check.arguments = ["--config-file=\(Self.search.appendingPathComponent("session.conf").path)", "--", python, "-B",
                           Self.search.appendingPathComponent("check.py").path, mode, marker.path, CommandLine.arguments[0],
                           "TelegramTests.\(type(of: self))/\(test)"]
        check.environment = ProcessInfo.processInfo.environment.merging(["HOME": folder.path, "XDG_CONFIG_HOME": folder.path, "XDG_DATA_HOME": folder.path, "TG_OFFLINE_SEED_SEARCH": "1"]) { $1 }
        check.standardOutput = output
        try check.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        check.waitUntilExit()
        return (check.terminationStatus, text)
    }

    #if os(Linux)
    private static func visibleChat(in view: LoomHostView) -> LoomView? {
        if let page = view as? LoomView, !page.isHiddenOrHasHiddenAncestor, !page.visibleRect.isEmpty,
           let field = page.element(id: "chat.input.text"), page.automationVisible(field) { return page }
        return view.subviews.lazy.compactMap { visibleChat(in: $0) }.first
    }

    private func liveSample(_ marker: String) throws {
        LinuxServices.install(options: StartServices.options())
        let program = try LoomHostProgram([], size: TelegramStart.size)
        LinuxPlatform.install(searchProvider: (busName: StartSearch.busName, objectPath: StartSearch.objectPath))
        let start = try TelegramStart(folder: folder.appendingPathComponent("root"), size: program.size, isDark: false, warn: { print($0) })
        start.start(sample: folder.path)

        let activate = URL(fileURLWithPath: marker).lastPathComponent == "activate"
        let timer = Foundation.Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
            guard let sent = try? URL(fileURLWithPath: marker).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return }
            let page = Self.visibleChat(in: start.window.root)
            let title = page?.element(id: "title|title").flatMap { page?.automationVisible($0) == true ? $0.style.text : nil }
            let elapsed = Date().timeIntervalSince(sent)
            if activate && title != "Alice Cooper" && elapsed < 15 { return }
            if !activate && page == nil && elapsed < 2 { return }
            timer.invalidate()
            if activate {
                XCTAssertNotNil(page, "missing visible composer")
                XCTAssertEqual(title, "Alice Cooper")
            } else {
                XCTAssertNil(page, "search alone opened a composer")
            }
            Platform.current.application.terminate()
        }
        defer { timer.invalidate() }
        XCTAssertTrue(try program.run(start.window, title: "Telegram"))
        XCTAssertFalse(timer.isValid, "window closed before the search was checked")
        start.finish()
    }
    #endif

    func testTheSearchOfTheDesktopFindsTheChatAndAChosenResultOpensIt() throws {
        #if os(Linux)
        if let marker = ProcessInfo.processInfo.environment["TG_SEARCH_TEST_MARKER"] { return try liveSample(marker) }
        #endif
        let test = String(#function.dropLast(2))
        let control = try run("control", test: test), chosen = try run("activate", test: test)
        XCTAssertEqual(control.status, 0, control.output)
        XCTAssertEqual(chosen.status, 0, chosen.output)
        XCTAssertTrue(chosen.output.contains("Alice Cooper"), chosen.output)
    }
}
