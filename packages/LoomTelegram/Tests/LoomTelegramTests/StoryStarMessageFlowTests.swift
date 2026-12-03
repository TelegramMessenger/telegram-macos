import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI

final class StoryStarMessageFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the amount starts at the caller's current price or 10, never below the stream's minimum + 1, on a logarithmic slider up to 10000",
        "dragging right past the balance while the amount is below it stops at balance + 1 first; reaching the balance plays the level-change haptic",
        "the perks follow the amount: pin minutes, characters and emoji (getEffectiveStarConfig)",
        "the info text names the story's peer; the message preview shows the draft with the paid Stars",
        "the button reads Add <N Stars>; it (and Return) opens the Stars top-up when the amount exceeds the balance, otherwise hands the amount to the caller, then closes",
        "the close button closes without a callback; analytics screen stories.live.star_message",
    ]

    private final class Stubs {
        var calls: [String] = []
        var updateBalance: ((Value) -> Void)?
        var previews: [Int] = []
    }

    private func runtime(_ stubs: Stubs, amount: Int = 10, balance: Int = 1000) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.live.starmessage.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("storyStarMessage.balance") { _, _, update in
            update(.int(balance))
            stubs.updateBalance = update
            return {}
        }
        libraries.implement("storyStarMessage.preview") { args in
            stubs.previews.append(args[0].asInt ?? -1)
            return .record([
                "id": .string("ssm.0"), "kind": .string("message"), "h": .double(32), "bw": .double(100), "bh": .double(26),
                "bg": .string("#3E9CDFFF"), "blur": .bool(false), "spark": .bool(true), "ins": .bool(false), "t0": .double(0), "d": .double(0), "flash": .double(0),
                "av": .record(["n": .string(""), "x": .double(2), "y": .double(2), "label": .string("")]),
                "texts": .list([]), "chips": .list([]), "icons": .list([]), "labels": .list([]),
                "label": .string("Me"), "value": .string("hello"),
            ])
        }
        libraries.implement("storyStarMessage.position") { args in .int(args[0].asInt ?? 0) }
        libraries.implement("storyStarMessage.clampPosition") { args in .int(max(5, args[0].asInt ?? 0)) }
        libraries.implement("storyStarMessage.amountAt") { args in .int(args[0].asInt ?? 0) }
        libraries.implement("storyStarMessage.config") { args in
            let amount = args[0].asInt ?? 0
            return .record(["minutes": .int(amount >= 100 ? 5 : 1), "length": .int(amount >= 100 ? 110 : 60), "emojis": .int(amount >= 100 ? 3 : 1)])
        }
        libraries.implement("storyStarMessage.colors") { _ in .list([.string("#ff0000"), .string("#ff0000")]) }
        libraries.implement("storyStarMessage.badgeLayout") { args in
            .record([
                "width": .double(100), "inset": .double(21),
                "textWidth": .double(27), "textHeight": .double(32), "textTop": .double(10), "starTop": .double(9),
                "spans": .list([.record(["text": args[0]])]),
            ])
        }
        libraries.implementAction("storyStarMessage.haptic") { _, _ in stubs.calls.append("haptic") }
        libraries.implementAction("storyStarMessage.submit") { args, _ in stubs.calls.append("submit \(args[0].asInt ?? -1) \(args[1].asInt ?? -1)") }
        libraries.implementAction("ui.done") { args, _ in stubs.calls.append(args.isEmpty ? "done" : "unexpected result") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: path.deletingLastPathComponent())).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("stories.live.star_message"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: document, initialState: ["amount": .int(amount), "position": .int(amount), "peerTitle": .string("Alice")], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    private func slide(_ runtime: LoomRuntime, _ progress: Double) throws {
        let slider = try XCTUnwrap(element(runtime, "amount"))
        runtime.perform(action: try XCTUnwrap(slider.style.onChange), on: slider, arguments: [.double(progress)])
        _ = runtime.flush()
    }

    func testSliderSnapsAtBalanceAndUpdatesPerksAndButton() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, amount: 10, balance: 500)
        XCTAssertEqual(stubs.previews.last, 10)
        XCTAssertNotNil(element(runtime, "preview"))
        XCTAssertEqual(element(runtime, "info")?.style.text, "Story.LiveStream.StarMessage.HighlightInfo")
        try slide(runtime, 0.2)
        XCTAssertEqual(runtime.value(of: "position"), .int(501))
        XCTAssertEqual(runtime.value(of: "amount"), .int(501))
        try slide(runtime, 0.01)
        XCTAssertEqual(runtime.value(of: "amount"), .int(100))
        try slide(runtime, 0.05)
        XCTAssertEqual(runtime.value(of: "amount"), .int(500))
        XCTAssertEqual(stubs.calls, ["haptic"])
        try slide(runtime, 0)
        XCTAssertEqual(runtime.value(of: "amount"), .int(5))
        XCTAssertEqual(stubs.previews.last, 5)
        guard case let .record(button)? = runtime.value(of: "button") else { return XCTFail("button state") }
        XCTAssertEqual(button["title"]?.asString, "Story.LiveStream.StarMessage.Add")
    }

    func testAmountBadgeUsesTheFormattedCaptionAfterSliderChanges() throws {
        let runtime = try runtime(Stubs(), amount: 10, balance: 1000)
        func badgeText() throws -> String? {
            let caption = try XCTUnwrap(element(runtime, "amount-label"))
            guard case let .record(span)? = caption.style.spans.asList?.first else { return nil }
            return span["text"]?.asString
        }
        XCTAssertEqual(try badgeText(), "10")
        try slide(runtime, 0.05)
        XCTAssertEqual(try badgeText(), "500")
        XCTAssertEqual(element(runtime, "amount-badge")?.style.value, 0.05)
    }

    func testPrimarySubmitsOnceAndCloses() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, amount: 2500, balance: 1000)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["submit 2500 1000", "done"])
    }

    func testCloseButtonDoesNotSubmit() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs)
        XCTAssertTrue(runtime.handle("closeButton"))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["done"])
    }
}
