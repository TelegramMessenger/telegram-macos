import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-185):
// - Loads the sender and recipient peers (engine.data Peer) and shows the From row only when the sender peer is known (GiftLinkModalController.swift@91f5f9f2f1^:60, :317-342)
// - Header text: Info.NotUsed / Info.Used when there is a sender or the account is the recipient, else the gift duration (:168-180)
// - Link card with the t.me/giftcode link only when there is a sender or the account is the recipient (:183-196)
// - Copy button copies the link and toasts Share.Link.Copied (:187-189, :239-241)
// - To row: recipient peer, or GiftLink.NoRecipient when there is none (:84-107)
// - Gift row: 12 months shows the year duration, else N months (:109-111)
// - Reason row: giveaway / giveaway incomplete (no recipient) / gift / just gift (no sender) (:113-126)
// - Reason is a link only when the giveaway message is known; tap confirms lockdown navigation, closes and pushes the chat focused on the message (:128-142, :251-255)
// - Tapping the sender or recipient opens peer info and closes the modal (:62-68, :245-249)
// - Date row with the full date (:146)
// - Footer: used shows Info.Used.Info(usedDate); unused without recipient shows Info.NotUsed.Info whose [link](share) opens the share sheet (:210-218, :243-244)
// - Primary button title: Use Link when usable (unused and to nobody or to the account), else OK (:39-46, :274-285)
// - Primary: when usable applies the gift code (applyPremiumGiftCode), plays confetti, toasts GiftLink.UseSuccess and closes; otherwise just closes (:294-305)
// - Header close button closes the modal; analytics screen boostsGiftLink (:263, :289-291)

final class GiftLinkFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("BoostUI/Sources/BoostUI/Loom/boost.giftlink.loom"), encoding: .utf8)
    }

    private func peer(_ id: String, _ title: String) -> Value {
        .record(["id": .string(id), "title": .string(title), "avatar": .string("peer:" + id)])
    }

    private func rowLayout(_ args: [Value]) -> Value {
        [
            "left": [["text": args[1]]], "leftWidth": 45, "leftHeight": 16,
            "right": [["text": args[2]]], "rightWidth": 50, "rightHeight": 16,
            "height": args[0].text == "reason" ? 56 : 40,
        ]
    }

    private func make(_ record: [String: Value], columnWidth: @escaping ([Value]) -> Value = { _ in .double(60) }, tableRow: (([Value]) -> Value)? = nil, calls: @escaping (String, [Value]) -> Void) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        var base: [String: Value] = ["ready": .bool(true), "link": .string("t.me/giftcode/abc"), "hasFrom": .bool(false), "toMe": .bool(false), "hasTo": .bool(false), "canUse": .bool(false), "isGiveaway": .bool(false), "hasMessage": .bool(false), "months": .int(3), "date": .string("1 Jan"), "usedDate": .null, "from": .null, "to": .null]
        for (k, v) in record { base[k] = v }
        let state = Value.record(LoomRecord(base))
        libraries.implementSource("giftLink.state") { _, _, update in update(state); return {} }
        libraries.implement("giftLink.columnWidth", columnWidth)
        libraries.implement("giftLink.tableRow", tableRow ?? rowLayout)
        for name in ["copy", "share", "openPeer", "openMessage", "apply"] {
            libraries.implementAction("giftLink." + name) { args, _ in calls(name, args) }
        }
        libraries.implementAction("ui.toast") { args, _ in calls("toast", args) }
        libraries.implementAction("ui.done") { args, _ in calls("done", args) }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func title(_ runtime: LoomRuntime) -> String? {
        guard case let .record(fields)? = runtime.value(of: "button") else { return nil }
        return fields["title"]?.asString
    }

    private func taps(_ element: Element) -> [Element] {
        var result: [Element] = []
        func visit(_ e: Element) { if e.style.onTap != nil { result.append(e) }; e.children.forEach(visit) }
        visit(element)
        return result
    }

    private func ids(_ runtime: LoomRuntime) -> [String: Element] {
        var ids: [String: Element] = [:]
        func visit(_ e: Element) { if !e.style.id.isEmpty { ids[e.style.id] = e }; e.children.forEach(visit) }
        visit(runtime.root)
        return ids
    }

    func testColumnWidthReceivesLiveViewport() throws {
        var widths: [Double] = []
        let runtime = try make([:], columnWidth: { args in
            if let width = args.dropFirst().first?.asDouble {
                widths.append(width)
            }
            return .double(60)
        }) { _, _ in }
        XCTAssertEqual(widths.last, 340)
        runtime.set("viewportWidth", .int(280))
        _ = runtime.flush()
        XCTAssertEqual(widths.last, 280)
        runtime.set("viewportWidth", .int(0))
        _ = runtime.flush()
        XCTAssertEqual(widths.last, 340)
        runtime.set("viewportWidth", .int(390))
        _ = runtime.flush()
        XCTAssertEqual(widths.last, 390)
    }

    func testDetailRowsUseNativeHeightsAndUpdateAtNewWidth() throws {
        var samples: [[Value]] = []
        let runtime = try make([:], tableRow: { args in
            samples.append(args)
            return self.rowLayout(args)
        }) { _, _ in }
        let table = try XCTUnwrap(ids(runtime)["rows"])
        var heights: [CGFloat] = []
        table.forEachDescendant { element in
            if element.kind == .hstack, let height = element.style.height { heights.append(height) }
        }
        XCTAssertEqual(heights, [40, 40, 56, 40])
        XCTAssertEqual(samples.filter { $0[0] == .string("reason") }.last?[4].asDouble, 340)
        runtime.set("viewportWidth", .int(280))
        _ = runtime.flush()
        XCTAssertEqual(samples.filter { $0[0] == .string("reason") }.last?[4].asDouble, 280)
    }

    func testUnusedGiftToMeShowsLinkAndApplies() throws {
        var calls: [String] = []
        let runtime = try make(["hasFrom": .bool(true), "toMe": .bool(true), "hasTo": .bool(true), "canUse": .bool(true), "from": peer("1", "Alice"), "to": peer("2", "Me")]) { name, _ in calls.append(name) }
        let ids = ids(runtime)
        XCTAssertNotNil(ids["link"])
        XCTAssertNotNil(ids["rows"])
        XCTAssertNil(ids["info"])
        XCTAssertEqual(title(runtime), "GiftLink.UseLink")
        let copy = try XCTUnwrap(ids["copy"])
        runtime.perform(action: try XCTUnwrap(copy.style.onTap), on: copy)
        _ = runtime.flush()
        XCTAssertEqual(calls, ["copy", "toast"])
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["copy", "toast", "apply", "toast", "done"])
    }

    func testUsedGiftClosesWithOK() throws {
        var calls: [String] = []
        let runtime = try make(["hasFrom": .bool(true), "toMe": .bool(true), "hasTo": .bool(true), "isGiveaway": .bool(true), "hasMessage": .bool(true), "usedDate": .string("2 Jan"), "from": peer("1", "Channel"), "to": peer("2", "Me")]) { name, _ in calls.append(name) }
        XCTAssertNotNil(ids(runtime)["info"])
        XCTAssertEqual(title(runtime), "Modal.OK")
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["done"])
    }

    func testNoRecipientHidesLinkAndShares() throws {
        var calls: [String] = []
        let runtime = try make(["canUse": .bool(true)]) { name, _ in calls.append(name) }
        let ids = ids(runtime)
        XCTAssertNil(ids["link"])
        XCTAssertNotNil(ids["info"])
        XCTAssertTrue(runtime.handle("link", [.string("share")]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["share"])
    }

    func testPeerAndReasonTapsOpenPeerAndMessage() throws {
        var calls: [(String, [Value])] = []
        let runtime = try make(["hasFrom": .bool(true), "hasTo": .bool(true), "isGiveaway": .bool(true), "hasMessage": .bool(true), "from": peer("1", "Channel"), "to": peer("2", "Bob")]) { name, args in calls.append((name, args)) }
        let tappable = taps(try XCTUnwrap(ids(runtime)["rows"]))
        XCTAssertEqual(tappable.count, 3)
        for element in tappable {
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }
        XCTAssertEqual(calls.map { $0.0 }, ["openPeer", "openPeer", "openMessage"])
        XCTAssertEqual(calls.map { $0.1 }, [[.string("close"), .string("1")], [.string("close"), .string("2")], [.string("close")]])
    }

    func testReasonWithoutMessageIsPlainAndOnlyShareLinkActs() throws {
        var calls: [String] = []
        let runtime = try make([:]) { name, _ in calls.append(name) }
        XCTAssertTrue(taps(try XCTUnwrap(ids(runtime)["rows"])).isEmpty)
        XCTAssertEqual(title(runtime), "Modal.OK")
        XCTAssertTrue(runtime.handle("link", [.string("https://t.me")]))
        _ = runtime.flush()
        XCTAssertTrue(calls.isEmpty)
    }
}
