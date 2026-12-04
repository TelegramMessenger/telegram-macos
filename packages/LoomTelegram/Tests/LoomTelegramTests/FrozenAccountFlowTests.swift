// Legacy behaviour (FrozenAccountController), each asserted below:
// 1. The duck, title and the three options (violation, read-only, appeal with its deadline) (primary appeals).
// 2. The accept button and Return run validateData: open freeze_appeal_url (default t.me/spambot) through the in-app link handler, then close (primary appeals).
// 3. The appeal link in the third option does the same; other links do nothing (appeal link).
// 4. The close button closes without appealing (dismiss).
// Changed on purpose: the deadline is freeze_until_date, as Telegram iOS's AccountFreezeInfoScreen shows it (legacy formatted freeze_since_date); without it the text has no date (appeal link).
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class FrozenAccountFlowTests: XCTestCase {
    private final class Calls {
        var actions: [String] = []
    }

    private func screen(deadline: String, calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("PasskeysUI/Sources/PasskeysUI/Loom/passkeys.frozenaccount.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("frozenAccount.deadline") { _, _, update in
            update(.string(deadline))
            return {}
        }
        libraries.implementAction("frozenAccount.openAppeal") { _, _ in calls.actions.append("appeal") }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            calls.actions.append("done")
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("FreezeAccount.OK"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("app.frozen_account"))
        XCTAssertNil(document.meta["closeButton"])
        let strings = [
            "FreezeAccount.Option3.Text": "Appeal via [@SpamBot](appeal) before %@.",
            "FreezeAccount.Option3.NoDeadline": "Appeal via [@SpamBot](appeal) to prevent deletion.",
        ]
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        var match: Element?
        runtime.root.forEachDescendant { element in
            if element.style.id == id { match = element }
        }
        return try XCTUnwrap(match, id)
    }

    func testPrimaryAppealsAndCloses() throws {
        let calls = Calls()
        let deadline = "December 10 at 12:30"
        let runtime = try screen(deadline: deadline, calls: calls)
        for id in ["header", "options", "violation", "read-only", "appeal"] {
            _ = try element(id, in: runtime)
        }
        XCTAssertEqual(try element("appeal-text", in: runtime).style.text, "Appeal via [@SpamBot](appeal) before \(deadline).")
        XCTAssertTrue(calls.actions.isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["appeal", "done"])
        XCTAssertEqual(runtime.value(of: "deadline"), .string(deadline))
    }

    func testAppealLinkWorksWithoutADeadline() throws {
        let calls = Calls()
        let runtime = try screen(deadline: "", calls: calls)
        let text = try element("appeal-text", in: runtime)
        XCTAssertEqual(text.style.text, "Appeal via [@SpamBot](appeal) to prevent deletion.")
        let link = try XCTUnwrap(text.style.onLink)
        runtime.perform(action: link, on: text, arguments: [.string("other")])
        XCTAssertTrue(calls.actions.isEmpty)
        runtime.perform(action: link, on: text, arguments: [.string("appeal")])
        XCTAssertEqual(calls.actions, ["appeal", "done"])
        XCTAssertEqual(runtime.value(of: "deadline"), .string(""))
    }

    func testDismissClosesWithoutAppealing() throws {
        let calls = Calls()
        let runtime = try screen(deadline: "", calls: calls)
        let button = try element("dismiss", in: runtime)
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        XCTAssertEqual(calls.actions, ["done"])
        XCTAssertEqual(runtime.value(of: "deadline"), .string(""))
    }
}
