import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class TermsFlowTests: XCTestCase {
    private var calls: [String] = []
    private var confirms: [String] = []
    private var update: ((Value) -> Void)?

    private func state(age: Int? = nil, active: Bool = true) -> Value {
        .record([
            "spans": .list([
                .record(["text": .string("Accept the "), "weight": .string("bold")]),
                .record(["text": .string("policy"), "link": .string("https://telegram.org/privacy")]),
                .record(["text": .string(" or ask "), "italic": .bool(true)]),
                .record(["text": .string("@bot"), "link": .string("@bot")]),
            ]),
            "age": age.map(Value.int) ?? .null,
            "active": .bool(active),
        ])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.terms.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("terms.state") { [unowned self] _, _, update in
            self.update = update
            update(initial)
            return {}
        }
        libraries.implementAction("terms.openLink") { [unowned self] args, _ in self.calls.append("openLink:" + args[0].text) }
        libraries.implementAction("terms.accept") { [unowned self] args, call in
            self.calls.append("accept:" + args[1].text)
            call.send(args[0].text, [])
        }
        libraries.implementAction("terms.deleteAccount") { [unowned self] _, _ in self.calls.append("deleteAccount") }
        libraries.implementAction("ui.confirm") { [unowned self] args, call in
            self.confirms.append(args[2].text + "|" + args[3].text)
            call.send(args[0].text, [])
        }
        libraries.implementAction("ui.toast") { [unowned self] args, _ in self.calls.append("toast:" + args[0].text) }
        libraries.implementAction("ui.done") { [unowned self] _, _ in self.calls.append("done") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "TermsOfService.Title")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["closable"], .bool(false))
        XCTAssertEqual(doc.meta["width"], .int(380))
        XCTAssertEqual(doc.meta["analytics"], .string("app.terms_of_service"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func settle(_ runtime: LoomRuntime) {
        for _ in 0..<4 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            _ = runtime.flush()
        }
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    func testTextUsesAScrollViewportBelowTheFixedTitle() throws {
        let runtime = try makeRuntime(state())
        let title = try XCTUnwrap(find(runtime, "title"))
        let terms = try XCTUnwrap(find(runtime, "terms"))
        let text = try XCTUnwrap(find(runtime, "text"))
        XCTAssertEqual(terms.kind, .scroll)
        XCTAssertTrue(terms.layoutChildren.contains { $0 === text })

        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 250))
        XCTAssertEqual(title.frame.height, 50)
        XCTAssertEqual(text.frame.minY, 60)
        XCTAssertEqual(terms.contentSize.height, text.frame.height + 60)
        XCTAssertTrue(calls.isEmpty)
    }

    func testAcceptWithoutAgeAcceptsAndCloses() throws {
        let runtime = try makeRuntime(state())
        XCTAssertTrue(runtime.handle("primary"))
        settle(runtime)
        XCTAssertTrue(confirms.isEmpty)
        XCTAssertEqual(calls, ["accept:", "done"])
    }

    func testAgeIsConfirmedBeforeAccepting() throws {
        let runtime = try makeRuntime(state(age: 18))
        XCTAssertTrue(runtime.handle("primary"))
        settle(runtime)
        XCTAssertEqual(confirms, ["TermsOfService.ConfirmAge|TermsOfService.Accept.ConfirmAge"])
        XCTAssertEqual(calls, ["accept:", "done"])
    }

    func testMentionRemembersTheBotForAcceptAndUrlsOpen() throws {
        let runtime = try makeRuntime(state())
        let text = try XCTUnwrap(find(runtime, "text"))
        let onLink = try XCTUnwrap(text.style.onLink)
        runtime.perform(action: onLink, on: text, arguments: [.string("https://telegram.org/privacy")])
        runtime.perform(action: onLink, on: text, arguments: [.string("@bot")])
        settle(runtime)
        XCTAssertEqual(runtime.value(of: "bot"), .string("@bot"))
        XCTAssertTrue(runtime.handle("primary"))
        settle(runtime)
        XCTAssertEqual(calls, ["openLink:https://telegram.org/privacy", "toast:TermsOfService.ProceedBot", "accept:@bot", "done"])
    }

    func testDeclineAsksTwiceThenDeletesTheAccount() throws {
        let runtime = try makeRuntime(state())
        XCTAssertTrue(runtime.handle("cancel"))
        settle(runtime)
        XCTAssertEqual(confirms, ["TermsOfService.Disagree.Text|TermsOfService.Disagree.OK", "TermsOfService.Disagree.Text.Last|TermsOfService.Disagree.Text.Last.OK"])
        XCTAssertEqual(calls, ["deleteAccount"])
    }

    func testTermsClearedElsewhereCloseTheModalOnce() throws {
        let runtime = try makeRuntime(state())
        update?(state(active: false))
        _ = runtime.flush()
        update?(state(active: false))
        settle(runtime)
        XCTAssertEqual(calls, ["done"])
        XCTAssertTrue(runtime.handle("accepted"))
        settle(runtime)
        XCTAssertEqual(calls, ["done"])
    }
}
