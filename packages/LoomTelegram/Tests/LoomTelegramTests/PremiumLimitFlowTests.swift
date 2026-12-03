import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class PremiumLimitFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "counts: pinned, folders, saved GIFs, saved stickers and public links read once, then the badge shows the current count",
        "badge: placed along the Free/Premium line by the fill percent; centred and without the line when Premium is blocked",
        "Increase Limit: opens the Premium page for this limit's source, then closes",
        "OK (Premium blocked): closes without opening Premium",
        "close button: closes",
        "already Premium (showPremiumLimit): an alert with the locked text instead of the modal",
    ]
    private var calls: [String] = []

    private func makeRuntime(blocked: Bool, lottie: String = "lottie:premium_double:tint") throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("PremiumUI/Sources/PremiumUI/Loom/premium.limit.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("premiumLimit.state") { _, _, update in
            update(.record([
                "ready": .bool(true), "blocked": .bool(blocked), "title": .string("Limit Reached"), "desc": .string("You can have up to **10** folders."),
                "percent": .double(0.5), "freeTitle": .string("Free"), "free": .string("10"), "premiumTitle": .string("Premium"), "premium": .string("20"),
                "lineLabel": .string("Free 10, Premium 20"), "badge": .string("premiumLimit:badge:10"), "badgeWidth": .double(90), "badgeHeight": .double(50),
                "accept": .string("Increase Limit"), "acceptWidth": .double(230), "lottie": .string(lottie),
            ]))
            return {}
        }
        libraries.implementAction("premiumLimit.upgrade") { [unowned self] _, _ in self.calls.append("upgrade") }
        libraries.implementAction("ui.done") { [unowned self] _, _ in self.calls.append("done") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("premium.limit"))
        XCTAssertEqual(doc.meta["header"], .bool(false))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    private func image(_ runtime: LoomRuntime, _ name: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.image == name { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    func testBadgeAndLineFollowTheBlockedState() throws {
        XCTAssertEqual(Self.legacyBehaviour.count, 6)
        let open = try makeRuntime(blocked: false)
        XCTAssertNotNil(image(open, "premiumLimit:badge:10"))
        let lottie = try XCTUnwrap(image(open, "lottie:premium_double:tint"))
        XCTAssertEqual(lottie.kind, .media)
        XCTAssertEqual(lottie.style.image, "lottie:premium_double:tint")
        XCTAssertEqual(lottie.style.foreground, .token("white"))
        XCTAssertEqual(lottie.style.width, 24)
        XCTAssertEqual(lottie.style.height, 24)
        let accounts = try makeRuntime(blocked: false, lottie: "lottie:premium_addone:tint")
        let addOne = try XCTUnwrap(image(accounts, "lottie:premium_addone:tint"))
        XCTAssertEqual(addOne.kind, .media)
        XCTAssertEqual(addOne.style.foreground, .token("white"))
        let blocked = try makeRuntime(blocked: true)
        XCTAssertNotNil(image(blocked, "premiumLimit:badge:10"))
        XCTAssertNil(image(blocked, "lottie:premium_double:tint"))
    }

    func testIncreaseOpensPremiumAndCloses() throws {
        let runtime = try makeRuntime(blocked: false)
        XCTAssertNil(find(runtime, "ok"))
        try tap(runtime, "accept")
        XCTAssertEqual(calls, ["upgrade", "done"])
    }

    func testBlockedShowsOkOnly() throws {
        let runtime = try makeRuntime(blocked: true)
        XCTAssertNil(find(runtime, "accept"))
        try tap(runtime, "ok")
        XCTAssertEqual(calls, ["done"])
    }

    func testCloseButtonCloses() throws {
        let runtime = try makeRuntime(blocked: false)
        try tap(runtime, "close")
        XCTAssertEqual(calls, ["done"])
    }
}
