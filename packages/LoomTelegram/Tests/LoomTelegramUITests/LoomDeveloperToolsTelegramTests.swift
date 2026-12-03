import AppKit
@testable import LoomCore
import LoomCompiler
import LoomTelegram
@testable import LoomTools
import LoomUI
import XCTest

final class LoomDeveloperToolsTelegramTests: XCTestCase {
    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }

    private func workspace() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ name: String, _ source: String, to folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try source.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testScenariosInBothFormatsAndDeferredMockReply() throws {
        let folder = try workspace()
        let screen = try write("reply.loom", """
        import ui
        state reply = ""
        on received(value) { reply = value }
        Button("Ask") { ui.confirm("received", "Title", "Body", "OK", "Cancel") }.id("ask")
        """, to: folder)
        let json = try write("reply.mock.json", """
        {"state":{"reply":"base"},"scenarios":{"error":{"state":{"reply":"retry"},"libraries":{"ui.confirm":{"reply":{"handler":"received","args":["accepted"],"delayMs":10}}}}}}
        """, to: folder)
        let fixture = try write("reply.test.loom", """
        test "async reply" {
            scenario("error"); expect(state("reply") == "retry")
            tap("ask"); expectCall("ui.confirm", count: 1)
            expect(state("reply") == "retry")
            advance(10); expect(state("reply") == "accepted")
        }
        """, to: folder)
        XCTAssertEqual(try LoomDeveloperTools().test(fixture).failed, 0)
        try FileManager.default.removeItem(at: json)
        _ = try write("reply.mock.loom", """
        scenario "dark" { state(reply: "loom"); theme("dark") }
        """, to: folder)
        XCTAssertEqual(try LoomScenarioFile.load(beside: screen).resolve("dark").state["reply"], .string("loom"))
    }

    func testCheckAndRunReportMalformedMockReplies() throws {
        let folder = try workspace()
        let screen = try write("bad.loom", """
        import ui
        Button("Ask") { ui.confirm("received", "Title", "Body", "OK", "Cancel") }.id("ask")
        """, to: folder)
        _ = try write("bad.mock.json", """
        {"libraries":{"ui.confirm":{"replies":["received"]}},"actions":[{"tap":"ask"}]}
        """, to: folder)
        let cli = LoomDeveloperCommand(currentDirectory: folder)
        let check = cli.run(["check", screen.path, "--json"])
        XCTAssertFalse(check.ok)
        XCTAssertTrue(check.message.contains("replies must be records"))
        XCTAssertThrowsError(try LoomDeveloperTools().run(screen)) { error in
            XCTAssertTrue(String(describing: error).contains("replies must be records"))
        }
    }
}
