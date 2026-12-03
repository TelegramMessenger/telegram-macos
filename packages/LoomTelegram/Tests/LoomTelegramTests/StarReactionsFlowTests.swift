import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StarReactionsFlowTests: XCTestCase {
    private final class Calls {
        var actions: [(String, [Value])] = []
        var updateDetails: ((Value) -> Void)?
        var updateBalance: ((Value) -> Void)?
        var stoppedSources = 0
    }

    private func peer(_ id: String, _ name: String) -> Value {
        .record(["id": .string(id), "title": .string(name), "name": .string(name), "avatar": .string("peer:" + id)])
    }

    private func details(showMe: Bool = true, sent: Int? = nil) -> Value {
        let sender = peer("2", "Alice")
        return .record([
            "ready": .bool(true),
            "title": .string("Lab Channel"),
            "hasPeer": .bool(true),
            "showMe": .bool(showMe),
            "own": peer("1", "Lab User"),
            "sent": sent.map(Value.int) ?? .null,
            "identity": .null,
            "leaders": .list([
                .record(["key": .int(0), "peer": sender, "mine": .bool(false), "amount": .int(55), "anonymous": .bool(false)]),
                .record(["key": .int(1), "peer": .null, "mine": .bool(false), "amount": .int(5), "anonymous": .bool(true)]),
            ]),
        ])
    }

    private func screen(_ calls: Calls, balance: Int, maximum: Int = 1000, showMe: Bool = true, live: Bool = false) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.reaction.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("starReactions.details") { _, _, update in
            calls.updateDetails = update
            update(self.details(showMe: showMe))
            return {
                calls.updateDetails = nil
                calls.stoppedSources += 1
            }
        }
        libraries.implementSource("starReactions.balance") { _, _, update in
            calls.updateBalance = update
            update(.int(balance))
            return {
                calls.updateBalance = nil
                calls.stoppedSources += 1
            }
        }
        libraries.implementSource("starReactions.identities") { _, _, update in
            update(live ? .list([]) : .list([self.peer("3", "My Channel")]))
            return { calls.stoppedSources += 1 }
        }
        libraries.implement("starReactions.sliderPosition") { args in
            .int(min(args[1].asInt ?? 1, (args[0].asInt ?? 0) * 10))
        }
        libraries.implement("starReactions.amountAt") { args in
            let limit = args[1].asInt ?? 1
            return .int(min(limit, max(1, (args[0].asInt ?? 0) / 10)))
        }
        libraries.implement("starReactions.colors") { _ in .list([.string("#ffac04"), .string("#ffca35")]) }
        libraries.implement("starReactions.shortCount") { .string($0[0].text) }
        libraries.implement("starReactions.inlineStar") { .list([.record(["text": $0[0]])]) }
        libraries.implement("starReactions.badgeLayout") { args in
            return .record([
                "width": .int(100), "inset": .int(18), "textWidth": .int(33), "textHeight": .int(32), "textTop": .int(10), "starTop": .int(9),
                "spans": .list([.record(["text": args[0], "host": "amount", "gen": .int(1)])]),
            ])
        }
        for name in ["starReactions.haptic", "starReactions.updatePrivacy", "starReactions.topUp", "starReactions.send", "starReactions.openSender", "navigate.link", "ui.menu", "ui.done"] {
            libraries.implementAction(name) { args, _ in calls.actions.append((name, args)) }
        }

        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("stars.reaction"))
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["ready"], .string("details"))
        XCTAssertNil(doc.meta["closeButton"])
        let runtime = LoomRuntime(document: doc, initialState: ["live": .bool(live), "maximum": .int(maximum)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func amountStarAssets(_ runtime: LoomRuntime) -> [String] {
        let names = ["lottie:star_currency_new:once", "lottie:star_currency_new:still:tint"]
        var assets: [String] = []
        runtime.root.forEachDescendant { element in
            if element.kind == .media, names.contains(element.style.image) {
                assets.append(element.style.image)
            }
        }
        return assets
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func slide(_ runtime: LoomRuntime, to progress: Double) throws {
        let slider = try XCTUnwrap(element(runtime, "amount"))
        runtime.perform(action: try XCTUnwrap(slider.style.onChange), on: slider, arguments: [.double(progress)])
        _ = runtime.flush()
    }

    func testSendAsAndAnonymityUseTheSameIdentityForPreviewPrivacyAndSend() throws {
        let calls = Calls()
        let runtime = try screen(calls, balance: 100, showMe: false)
        let caption = try XCTUnwrap(element(runtime, "amount-label"))
        XCTAssertEqual(caption.style.spans, .list([.record(["text": "50", "host": "amount", "gen": .int(1)])]))
        XCTAssertEqual(amountStarAssets(runtime), ["lottie:star_currency_new:once"])
        XCTAssertEqual(runtime.value(of: "showMe"), .bool(false))
        try tap(runtime, "send-as")
        XCTAssertEqual(calls.actions[0].0, "ui.menu")
        XCTAssertEqual(calls.actions[0].1, [.string("identityPicked"), .list([
            .record(["id": .string("1"), "title": .string("Lab User"), "checked": .bool(true)]),
            .record(["id": .string("3"), "title": .string("My Channel"), "checked": .bool(false)]),
        ])])
        XCTAssertTrue(runtime.handle("identityPicked", [.string("3")]))
        try tap(runtime, "show-me")
        XCTAssertEqual(calls.actions[1].0, "starReactions.updatePrivacy")
        XCTAssertEqual(calls.actions[1].1, [.string("3")])
        calls.updateDetails?(details(showMe: false, sent: 15))
        try slide(runtime, to: 0.6)
        XCTAssertEqual(element(runtime, "sender.mine")?.style.accessibilityLabel, "My Channel")
        XCTAssertEqual(runtime.value(of: "showMe"), .bool(true))
        XCTAssertEqual(runtime.value(of: "identity"), peer("3", "My Channel"))
        try tap(runtime, "send")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions.map { $0.0 }, ["ui.menu", "starReactions.updatePrivacy", "starReactions.send", "ui.done"])
        XCTAssertEqual(calls.actions[2].1, [.int(60), .string("3"), .string("slider-knob")])
        XCTAssertEqual(runtime.value(of: "sent"), .bool(true))
    }

    func testBalanceFeedbackAndTopUpKeepTheSheetOpenUntilItCanSend() throws {
        let calls = Calls()
        let runtime = try screen(calls, balance: 60)
        try slide(runtime, to: 0.6)
        try slide(runtime, to: 0.9)
        try tap(runtime, "send")
        XCTAssertEqual(calls.actions.map { $0.0 }, ["starReactions.haptic", "starReactions.topUp"])
        XCTAssertEqual(calls.actions.last?.1, [.int(90)])
        XCTAssertEqual(runtime.value(of: "sent"), .bool(false))
        calls.updateBalance?(.int(90))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions.map { $0.0 }, ["starReactions.haptic", "starReactions.topUp", "starReactions.send", "ui.done"])
        XCTAssertEqual(calls.actions[2].1, [.int(90), .string("1"), .string("slider-knob")])
    }

    func testClosingAndSenderProfileRouting() throws {
        let calls = Calls()
        let runtime = try screen(calls, balance: 100)
        XCTAssertEqual(element(runtime, "send")?.style.justify, "center")
        XCTAssertFalse(element(runtime, "send")?.style.accessibilityLabel.contains("🤡") ?? true)
        XCTAssertFalse(element(runtime, "balance")?.style.accessibilityLabel.contains("🤡") ?? true)
        try tap(runtime, "sender.1")
        XCTAssertTrue(calls.actions.isEmpty)
        try tap(runtime, "sender.0")
        XCTAssertEqual(calls.actions.map { $0.0 }, ["ui.done", "starReactions.openSender"])
        XCTAssertEqual(calls.actions.last?.1, [.string("2")])
        let terms = try XCTUnwrap(element(runtime, "terms"))
        runtime.perform(action: try XCTUnwrap(terms.style.onLink), on: terms, arguments: [.string("https://telegram.org/tos/stars")])
        _ = runtime.flush()
        XCTAssertEqual(calls.actions.last?.0, "navigate.link")
        XCTAssertEqual(calls.actions.last?.1, [.string("https://telegram.org/tos/stars")])
    }

    func testLiveFirstPointerMoveSnapsBeforeRawPositionBecomesTheBalanceAmount() throws {
        let calls = Calls()
        let runtime = try screen(calls, balance: 60, maximum: 1000, live: true)
        try slide(runtime, to: 0)
        runtime.set("liveSliderPointer", .record(["fraction": .double(0.1), "maySnap": .bool(true)]))
        try slide(runtime, to: 0.02)
        XCTAssertEqual(runtime.value(of: "slider"), .int(610))
        XCTAssertEqual(element(runtime, "amount")?.style.accessibilityValue, .string("61"))
        XCTAssertEqual(runtime.value(of: "liveSliderPointer"), .null)

        runtime.set("liveSliderPointer", .record(["fraction": .double(0.8), "maySnap": .bool(false)]))
        try slide(runtime, to: 0.85)
        XCTAssertEqual(element(runtime, "amount")?.style.accessibilityValue, .string("80"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions.map { $0.0 }, ["starReactions.topUp"])
        XCTAssertEqual(calls.actions.last?.1, [.int(80)])
    }

    func testLivePointerAtExactRawBalanceDoesNotSnap() throws {
        let calls = Calls()
        let runtime = try screen(calls, balance: 125, maximum: 1000, live: true)
        try slide(runtime, to: 0)
        runtime.set("liveSliderPointer", .record(["fraction": .double(0.125), "maySnap": .bool(true)]))
        try slide(runtime, to: Double(0.125).nextUp)
        XCTAssertEqual(runtime.value(of: "slider"), .int(125))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions.map { $0.0 }, ["starReactions.send", "ui.done"])
        XCTAssertEqual(calls.actions.first?.1, [.int(12), .string("1"), .string("slider-knob")])
    }

    func testLiveWheelUsesRawPositionWithoutSnappingOrSending() throws {
        let calls = Calls()
        let runtime = try screen(calls, balance: 60, live: true)
        XCTAssertTrue(runtime.handle("liveSliderWheel", [.double(0.90001)]))
        XCTAssertEqual(runtime.value(of: "slider"), .int(901))
        XCTAssertEqual(element(runtime, "amount")?.style.accessibilityValue, .string("90"))
        XCTAssertTrue(calls.actions.isEmpty)
        XCTAssertEqual(runtime.value(of: "snappedAtBalance"), .bool(false))
        XCTAssertTrue(runtime.handle("liveSliderWheel", [.double(0.6)]))
        XCTAssertEqual(calls.actions.map { $0.0 }, ["starReactions.haptic"])
        XCTAssertEqual(element(runtime, "amount")?.style.accessibilityValue, .string("60"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions.map { $0.0 }, ["starReactions.haptic", "starReactions.send", "ui.done"])
    }

    func testWheelKeepsSingleStarAndDoesNotAffectMessageAmounts() throws {
        let liveCalls = Calls()
        let live = try screen(liveCalls, balance: 1, maximum: 1, live: true)
        XCTAssertTrue(live.handle("liveSliderWheel", [.double(0.5)]))
        XCTAssertEqual(live.value(of: "slider"), .int(1))
        XCTAssertEqual(element(live, "amount")?.style.disabled, true)
        XCTAssertEqual(element(live, "amount")?.style.accessibilityValue, .string("1"))
        XCTAssertEqual(liveCalls.actions.map { $0.0 }, ["starReactions.haptic"])

        let messageCalls = Calls()
        let message = try screen(messageCalls, balance: 100)
        XCTAssertTrue(message.handle("liveSliderWheel", [.double(0.6)]))
        XCTAssertEqual(message.value(of: "slider"), .null)
        XCTAssertTrue(messageCalls.actions.isEmpty)
    }

    func testMessageSingleStarLimitUsesTheLegacyTailAndSendsOneStar() throws {
        let calls = Calls()
        let runtime = try screen(calls, balance: 1, maximum: 1)
        XCTAssertEqual(element(runtime, "amount")?.style.disabled, true)
        XCTAssertEqual(element(runtime, "amount")?.style.accessibilityValue, .string("1"))
        XCTAssertEqual(element(runtime, "amount-badge")?.style.value, 1)
        XCTAssertTrue(runtime.handle("liveSliderWheel", [.double(0.5)]))
        XCTAssertEqual(runtime.value(of: "slider"), .null)
        XCTAssertTrue(calls.actions.isEmpty)
        try tap(runtime, "send")
        XCTAssertEqual(calls.actions.map { $0.0 }, ["starReactions.send", "ui.done"])
        XCTAssertEqual(calls.actions.first?.1, [.int(1), .string("1"), .string("slider-knob")])
    }

    func testLivePreviewAndSingleStarLimitUseTheSameAmountAsSend() throws {
        let calls = Calls()
        let runtime = try screen(calls, balance: 1, maximum: 1, live: true)
        XCTAssertNil(element(runtime, "show-me"))
        XCTAssertNotNil(element(runtime, "live-preview"))
        XCTAssertNotNil(element(runtime, "dismiss"))
        XCTAssertEqual(element(runtime, "amount")?.style.disabled, true)
        XCTAssertEqual(element(runtime, "amount-badge")?.style.value, 0)
        let caption = try XCTUnwrap(element(runtime, "amount-label"))
        XCTAssertEqual(caption.style.spans, .list([.record(["text": "1", "host": "amount", "gen": .int(1)])]))
        XCTAssertEqual(caption.style.width, 33)
        XCTAssertEqual(caption.style.height, 32)
        XCTAssertEqual(amountStarAssets(runtime), ["lottie:star_currency_new:still:tint"])
        try tap(runtime, "dismiss")
        XCTAssertEqual(calls.actions.map { $0.0 }, ["ui.done"])
        try tap(runtime, "send")
        XCTAssertEqual(calls.actions.map { $0.0 }, ["ui.done", "starReactions.send", "ui.done"])
        XCTAssertEqual(calls.actions[1].1, [.int(1), .string("1"), .string("slider-knob")])
        runtime.stopSources()
        XCTAssertEqual(calls.stoppedSources, 3)
    }
}
