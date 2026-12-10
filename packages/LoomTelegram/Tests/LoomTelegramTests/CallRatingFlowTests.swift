import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class CallRatingFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "stars: five accent stars; a click lights the stars up to it",
        "after 0.15 s: closes, then below 4 stars opens the call feedback form, otherwise sends the rating with no comment",
        "Not Now: closes without rating",
    ]
    private var calls: [String] = []
    private var reply: (() -> Void)?

    private func makeRuntime() throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CallsUI/Sources/CallsUI/Loom/calls.rating.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("callRating.wait") { [unowned self] args, call in
            self.calls.append("wait:" + args[1].text)
            self.reply = { call.send(args[0].text, [args[1]]) }
        }
        libraries.implementAction("callRating.openFeedback") { [unowned self] args, _ in self.calls.append("feedback:" + args[0].text) }
        libraries.implementAction("callRating.rate") { [unowned self] args, _ in self.calls.append("rate:" + args[0].text) }
        libraries.implementAction("ui.done") { [unowned self] _, _ in self.calls.append("done") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("call.rating"))
        XCTAssertEqual(doc.meta["button"], .string("Call.RatingModal.NotNow"))
        XCTAssertEqual(doc.meta["size"], .string("fixed"))
        XCTAssertEqual(doc.meta["border"], .bool(true))
        XCTAssertEqual(doc.meta["contentFlowsBehind"], .bool(false))
        XCTAssertEqual(Self.legacyBehaviour.count, 3)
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

    func testAStarHighlightsUpToItThenSubmitsAndCloses() throws {
        let runtime = try makeRuntime()
        for i in 1...5 { XCTAssertNotNil(find(runtime, "star\(i)")) }
        try tap(runtime, "star3")
        XCTAssertEqual(runtime.value(of: "stars"), .int(3))
        try tap(runtime, "star5")
        XCTAssertEqual(calls, ["wait:3"])
        try XCTUnwrap(reply)()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["wait:3", "feedback:3", "done"])
    }

    func testFourStarsSendTheRatingDirectly() throws {
        let runtime = try makeRuntime()
        try tap(runtime, "star4")
        try XCTUnwrap(reply)()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertEqual(calls, ["wait:4", "rate:4", "done"])
    }

    func testNotNowClosesWithoutRating() throws {
        let runtime = try makeRuntime()
        XCTAssertTrue(runtime.handle("primary", []))
        XCTAssertEqual(calls, ["done"])
    }

    func testNotNowCancelsAnOutstandingRating() throws {
        let runtime = try makeRuntime()
        try tap(runtime, "star2")
        XCTAssertTrue(runtime.handle("primary", []))
        try XCTUnwrap(reply)()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertEqual(calls, ["wait:2", "done"])
    }

    func testDismissingTheModalCancelsAnOutstandingRating() throws {
        let runtime = try makeRuntime()
        try tap(runtime, "star2")
        XCTAssertTrue(runtime.handle("willDisappear"))
        try XCTUnwrap(reply)()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertEqual(calls, ["wait:2"])
    }

    func testOnlyTheTappedStarAndThoseBeforeItLight() throws {
        let runtime = try makeRuntime()
        try tap(runtime, "star2")
        for i in 1...5 {
            var lit = false
            func visit(_ e: Element) { if e.style.image == "icon.callStarHighlighted" { lit = true }; e.children.forEach(visit) }
            visit(try XCTUnwrap(find(runtime, "star\(i)")))
            XCTAssertEqual(lit, i <= 2)
        }
    }
}
