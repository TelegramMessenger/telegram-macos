import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ForumSettingsFlowTests: XCTestCase {
    private final class Capabilities {
        var update: ((Value) -> Void)?
        var submissions: [[Value]] = []
        var reply: (() -> Void)?
    }

    private final class Fixture {
        let runtime: LoomRuntime
        let capabilities: Capabilities
        var submissions: [[Value]] { capabilities.submissions }

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("ForumSettingsUI/Sources/ForumSettingsUI/Loom/forum.settings.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let document = try Document(data: compiled.encoded())
            XCTAssertEqual(document.title, "ForumSettings.Title")
            let capabilities = Capabilities()
            self.capabilities = capabilities
            libraries.implementSource("forumSettings.state") { _, _, update in
                XCTAssertNil(capabilities.update)
                capabilities.update = update
                return { capabilities.update = nil }
            }
            libraries.implementAction("forumSettings.save") { args, call in
                capabilities.submissions.append(args)
                capabilities.reply = { call.send(args[0].text, []) }
            }
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.activateSources()
        }

        func publish(_ isForum: Bool, _ mode: String) {
            XCTAssertNotNil(capabilities.update)
            capabilities.update?(.record(["ready": .bool(true), "isForum": .bool(isForum), "mode": .string(mode)]))
            _ = runtime.flush()
        }

        func finish() {
            let sent = XCTestExpectation(description: "Save reply received")
            XCTAssertNotNil(capabilities.reply)
            capabilities.reply?()
            capabilities.reply = nil
            DispatchQueue.main.async { sent.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [sent], timeout: 1), .completed)
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "pending"), Value.null)
        }

        func row(_ id: String) -> Element? {
            func find(_ node: Element) -> Element? {
                if node.style.id == id { return node }
                return node.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(row(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
            _ = runtime.flush()
        }

        func selection(_ mode: String) {
            for id in ["sidebar", "tabs", "list"] {
                XCTAssertEqual(row(id)?.style.accessibilityValue, .string(id == mode ? "VoiceOver.Common.Selected" : "VoiceOver.Common.NotSelected"), id)
            }
        }
    }

    func testEnablingAndDisablingUsesTheCurrentDisplayMode() throws {
        let fixture = try Fixture()
        XCTAssertNil(fixture.row("toggle"))
        fixture.publish(false, "tabs")
        XCTAssertNil(fixture.row("tabs"))

        try fixture.tap("toggle")
        fixture.selection("tabs")
        try fixture.tap("sidebar")
        XCTAssertEqual(fixture.submissions, [["saved", .bool(true), "tabs"]])
        fixture.publish(true, "tabs")
        fixture.finish()

        try fixture.tap("toggle")
        XCTAssertNil(fixture.row("tabs"))
        fixture.publish(false, "tabs")
        fixture.finish()
        XCTAssertEqual(fixture.submissions, [["saved", .bool(true), "tabs"], ["saved", .bool(false), "tabs"]])
        XCTAssertNil(fixture.row("tabs"))
    }

    func testAllDisplayChoicesSaveAndFollowLivePeerChanges() throws {
        let fixture = try Fixture()
        fixture.publish(true, "tabs")
        fixture.selection("tabs")

        for mode in ["sidebar", "list", "tabs"] {
            try fixture.tap(mode)
            fixture.selection(mode)
            fixture.publish(true, mode)
            fixture.finish()
            fixture.selection(mode)
        }
        XCTAssertEqual(fixture.submissions, ["sidebar", "list", "tabs"].map { ["saved", .bool(true), .string($0)] })
        fixture.publish(true, "sidebar")
        fixture.selection("sidebar")
    }

    func testUnappliedChangeRestoresTheLivePeerStateAndAllowsRetry() throws {
        let fixture = try Fixture()
        fixture.publish(true, "sidebar")

        try fixture.tap("list")
        fixture.selection("list")
        fixture.finish()
        fixture.selection("sidebar")

        try fixture.tap("list")
        fixture.publish(true, "list")
        fixture.finish()
        fixture.selection("list")
        XCTAssertEqual(fixture.submissions, Array(repeating: ["saved", .bool(true), "list"], count: 2))
    }
}
