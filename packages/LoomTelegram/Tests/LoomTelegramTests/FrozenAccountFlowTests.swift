// Legacy behaviour (FrozenAccountController), each asserted below:
// 1. The duck, title and the three options (violation, read-only, appeal with its deadline) (primary appeals).
// 2. The accept button and Return run validateData: open freeze_appeal_url (default t.me/spambot) through the in-app link handler, then close (primary appeals, appeal link).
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
        var formatted: [Value] = []
        var configKeys: [String] = []
    }

    private func screen(deadline: Int, appealURL: Value = .null, formatted: String = "", calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/passkeys.frozenaccount.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("account.config") { args, _, update in
            let key = args.first?.asString ?? ""
            calls.configKeys.append(key)
            switch key {
            case "freeze_until_date": update(deadline == 0 ? .null : .int(deadline))
            case "freeze_appeal_url": update(appealURL)
            default: update(.null)
            }
            return {}
        }
        libraries.implement("app.fullDate") { args in
            calls.formatted.append(contentsOf: args)
            return .string(formatted)
        }
        libraries.implementAction("navigate.url") { args, _ in calls.actions.append("url \(args.first?.asString ?? "")") }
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
        let timestamp = 1_735_689_660
        let runtime = try screen(deadline: timestamp, formatted: deadline, calls: calls)
        for id in ["header", "options", "violation", "read-only", "appeal"] {
            _ = try element(id, in: runtime)
        }
        XCTAssertEqual(try element("appeal-text", in: runtime).style.text, "Appeal via [@SpamBot](appeal) before \(deadline).")
        XCTAssertTrue(calls.actions.isEmpty)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["url https://t.me/spambot", "done"])
        XCTAssertTrue(calls.formatted.contains(.int(timestamp)))
        XCTAssertEqual(runtime.value(of: "deadline"), .int(timestamp))
        XCTAssertEqual(Set(calls.configKeys), ["freeze_until_date", "freeze_appeal_url"])
    }

    func testAppealLinkWorksWithoutADeadline() throws {
        let calls = Calls()
        let runtime = try screen(deadline: 0, appealURL: .string("https://t.me/appealbot"), calls: calls)
        let text = try element("appeal-text", in: runtime)
        XCTAssertEqual(text.style.text, "Appeal via [@SpamBot](appeal) to prevent deletion.")
        let link = try XCTUnwrap(text.style.onLink)
        runtime.perform(action: link, on: text, arguments: [.string("other")])
        XCTAssertTrue(calls.actions.isEmpty)
        runtime.perform(action: link, on: text, arguments: [.string("appeal")])
        XCTAssertEqual(calls.actions, ["url https://t.me/appealbot", "done"])
        XCTAssertTrue(calls.formatted.isEmpty)
    }

    func testDismissClosesWithoutAppealing() throws {
        let calls = Calls()
        let runtime = try screen(deadline: -1, calls: calls)
        let button = try element("dismiss", in: runtime)
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        XCTAssertEqual(calls.actions, ["done"])
        XCTAssertTrue(calls.formatted.isEmpty)
    }
}
