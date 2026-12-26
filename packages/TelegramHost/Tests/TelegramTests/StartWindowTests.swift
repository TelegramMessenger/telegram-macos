import Foundation
@testable import TelegramStart
import XCTest

final class StartWindowTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("start-window-" + UUID().uuidString)
    private var root: URL { folder.appendingPathComponent("root") }
    private var place: URL { root.appendingPathComponent("window.json") }

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testThePlaceIsKeptInTheFolderOfTheAccounts() {
        let folder = URL(fileURLWithPath: "/tmp/one")
        XCTAssertEqual(TelegramStart.windowArguments(["--verbose"], keptIn: folder), ["--min-size", "380,550", "--place", "/tmp/one/window.json", "--verbose"])
        XCTAssertEqual(TelegramStart.windowArguments(["--size", "400,600"], keptIn: folder), ["--min-size", "380,550", "--size", "400,600"])
    }

    private func keptSize(after seconds: [UInt32]) throws -> [Double] {
        for wait in seconds {
            let program = Process(), before = try? Data(contentsOf: place)
            program.executableURL = Bundle.main.bundleURL.appendingPathComponent("Telegram")
            program.arguments = ["--root", root.path, "--sample", folder.path]
            program.environment = ProcessInfo.processInfo.environment.merging(["HOME": folder.path, "XDG_CONFIG_HOME": folder.path, "XDG_DATA_HOME": folder.path]) { $1 }
            try program.run()
            sleep(wait)
            program.terminate()
            program.waitUntilExit()
            guard let data = try? Data(contentsOf: place), data != before,
                  let kept = try JSONSerialization.jsonObject(with: data) as? [String: Any], let frame = kept["frame"] as? [[Double]] else { continue }
            XCTAssertEqual(program.terminationStatus, 0)
            return frame[1]
        }
        return []
    }

    func testTheWindowKeepsItsSizeWhenTheDesktopEndsTheProgram() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["DISPLAY"] != nil || environment["WAYLAND_DISPLAY"] != nil, "needs a display")

        XCTAssertEqual(try keptSize(after: [5, 15, 30]), [900, 640])

        try Data(#"{ "frame": [[10, 20], [700, 600]], "state": "normal" }"#.utf8).write(to: place)
        XCTAssertEqual(try keptSize(after: [5, 15, 30]), [700, 600])

        try Data("{".utf8).write(to: place)
        XCTAssertEqual(try keptSize(after: [5, 15, 30]), [900, 640])
    }
}
