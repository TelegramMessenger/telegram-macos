import Foundation
import XCTest

final class DesktopSearchTests: XCTestCase {
    private static let search = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Tests/search").standardizedFileURL
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        #if !os(Linux)
        throw XCTSkip("the search of the Linux desktop")
        #endif
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-search-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func which(_ name: String) -> String? {
        ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func run(_ mode: String) throws -> (status: Int32, output: String, texts: Set<String>) {
        try XCTSkipUnless(which("dbus-run-session") != nil && which("python3") != nil, "dbus-run-session and python3 are not installed")
        let session = which("dbus-run-session")!, python = which("python3")!
        let check = Process(), probe = Process()
        probe.executableURL = URL(fileURLWithPath: python)
        probe.arguments = ["-c", "import dbus"]
        probe.standardError = FileHandle.nullDevice
        try probe.run()
        probe.waitUntilExit()
        try XCTSkipIf(probe.terminationStatus != 0, "python3-dbus is not installed")
        let program = Bundle.main.bundleURL.appendingPathComponent("Telegram"), tree = folder.appendingPathComponent("tree-\(mode).json"), output = Pipe()
        check.executableURL = URL(fileURLWithPath: session)
        check.arguments = ["--config-file=\(Self.search.appendingPathComponent("session.conf").path)", "--", python, "-B", Self.search.appendingPathComponent("check.py").path, mode, tree.path, program.path,
                           "--root", folder.appendingPathComponent("root-\(mode)").path, "--day", "--sample", folder.path, "--wait", "40", "--shot", folder.appendingPathComponent("shot-\(mode).png").path, "--tree", tree.path]
        check.environment = ProcessInfo.processInfo.environment.merging(["HOME": folder.path, "XDG_CONFIG_HOME": folder.path, "XDG_DATA_HOME": folder.path, "TG_OFFLINE_SEED_SEARCH": "1"]) { $1 }
        check.standardOutput = output
        try check.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        check.waitUntilExit()
        let line = text.split(separator: "\n").last.map(String.init) ?? ""
        let texts = (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])?["texts"] as? [String] ?? []
        return (check.terminationStatus, text, Set(texts))
    }

    func testTheSearchOfTheDesktopFindsTheChatAndAChosenResultOpensIt() throws {
        let control = try run("control"), chosen = try run("activate")
        XCTAssertEqual(control.status, 0, control.output)
        XCTAssertEqual(chosen.status, 0, chosen.output)
        XCTAssertTrue(chosen.output.contains("Alice Cooper"), chosen.output)
        let opened = chosen.texts.subtracting(control.texts)
        XCTAssertFalse(opened.isEmpty, "the chat did not open: \(chosen.texts.symmetricDifference(control.texts))")
    }
}
