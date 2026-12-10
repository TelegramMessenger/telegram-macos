import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class WebAppTransferFlowTests: XCTestCase {
    private func compile(libraries: LoomLibraries, trust: LoomTrust = .app) throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("WebAppUI/Sources/WebAppUI/Loom/webapp.transferdata.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let modules = LoomScreenBuild.moduleFiles(root: file.deletingLastPathComponent())
        return try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: trust, modules: modules, sourceID: file.path)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    func testSelectionValidationImportAndDismissal() throws {
        let libraries = LoomTelegramLibraries.registry()
        var sourceCount = 0
        var calls: [String] = []
        libraries.implementSource("webTransfer.model") { _, _, update in
            sourceCount += 1
            update(.record([
                "bot": .record(["user": .record(["firstName": .string("Example"), "lastName": .string("Bot")])]),
                "botId": .int(42),
                "accounts": .list([
                    .record(["name": .string("Account one"), "timestamp": .int(1_710_843_360)]),
                    .record(["name": .string("Account two"), "timestamp": .int(1_710_929_760)]),
                ]),
            ]))
            return { sourceCount -= 1 }
        }
        libraries.implement("webTransfer.date") { [.int(1_710_843_360)] == $0 ? .string("March 19") : .string("March 20") }
        libraries.implementAction("webTransfer.select") { args, _ in calls.append("select \(args[0].text)") }
        libraries.implementAction("webTransfer.revealAccount") { args, _ in calls.append("reveal \(args[0].text)") }
        libraries.implementAction("ui.beep") { _, _ in calls.append("beep") }
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }

        let document = try Document(data: compile(libraries: libraries).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("bot.mini_app.data_transfer"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        func runtime() -> LoomRuntime {
            let value = LoomRuntime(document: document, libraries: libraries, trust: .app)
            value.activateSources()
            _ = value.flush()
            return value
        }
        let modal = runtime()
        XCTAssertEqual(sourceCount, 1)
        func tap(_ index: Int) throws {
            let row = try XCTUnwrap(element("account-\(index)", in: modal.root))
            modal.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = modal.flush()
        }

        XCTAssertTrue(modal.handle("primary"))
        _ = modal.flush()
        for index in 0..<2 {
            let frames = try XCTUnwrap(element("account-\(index)", in: modal.root)?.style.keyframes)
            XCTAssertEqual(frames.values["x"], [-3, 3])
            XCTAssertEqual(frames.restart, .int(1))
        }
        XCTAssertEqual(calls, ["beep", "reveal account-0"])
        try tap(0)
        XCTAssertEqual(modal.value(of: "selected"), .int(0))
        try tap(1)
        XCTAssertEqual(modal.value(of: "selected"), .int(1))
        try tap(1)
        XCTAssertEqual(modal.value(of: "selected"), .int(-1))
        XCTAssertTrue(modal.handle("primary"))
        XCTAssertEqual(modal.value(of: "validation"), .int(2))
        try tap(1)
        XCTAssertTrue(modal.handle("primary"))
        XCTAssertTrue(modal.handle("primary"))
        XCTAssertTrue(modal.handle("close"))
        XCTAssertEqual(calls, ["beep", "reveal account-0", "beep", "reveal account-0", "select 1", "done"])
        modal.stopSources()
        XCTAssertEqual(sourceCount, 0)

        calls.removeAll()
        let cancelled = runtime()
        XCTAssertTrue(cancelled.handle("choose", [.int(0)]))
        XCTAssertTrue(cancelled.handle("close"))
        XCTAssertTrue(cancelled.handle("primary"))
        XCTAssertEqual(calls, ["done"])
        cancelled.stopSources()
        XCTAssertEqual(sourceCount, 0)
    }

    func testTransferCapabilitiesRequireAppTrust() throws {
        let libraries = LoomTelegramLibraries.registry()
        XCTAssertThrowsError(try compile(libraries: libraries, trust: .user))
    }
}
