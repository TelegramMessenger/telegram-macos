import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-200):
// - inactiveChannelList() is fetched after a 0.5 s delay, combined with HiddenChats visibility, hidden peers are filtered out (InactiveChannelsLoomLibrary)
// - while the list is nil the "InactiveChannels.Header" header and a loading row are shown, the done button is disabled
// - Premium and not premium-blocked: the reason block (InactiveSource text, "InactiveChannels.BlockHeader", sentFailed icon) is shown
// - not Premium and not premium-blocked: the channels limit upsell is shown; tapping it opens PremiumBoardingController(.double_limits(.channels)) and keeps the screen open; ignored after the screen closed
// - premium-blocked: neither the reason block nor the upsell
// - a non-empty list shows the header and one selectable peer row per channel with its inactivity status
// - selecting/deselecting rows toggles the selection; the button ("InactiveChannels.OK") is enabled only with a selection
// - an empty list turns the button into "Modal.OK", enabled, which only closes the screen
// - a visibility change that hides a selected peer drops it from the selection
// - primary with a selection closes the screen, then asks confirmLockdownDestructiveAction (title "InactiveChannels.Title", compact titles joined by newlines, "InactiveChannels.OK"); on confirm ensurePeersAreLocallyAvailable then removePeerChat(reportChatSpam: false) for each peer under showModalProgress
// - primary runs once (closed flag), later presses do nothing
// - the close button closes the modal; analytics screen app.too_many_chats, removal analytics restricted to the removed peers

final class InactiveChannelsFlowTests: XCTestCase {
    private final class Stubs {
        var update: ((Value) -> Void)?
        var calls: [(name: String, args: [Value])] = []

        func send(channels: Value, premium: Bool = false, blocked: Bool = false) throws {
            try XCTUnwrap(update)(.record([
                "channels": channels,
                "isPremium": .bool(premium),
                "premiumIsBlocked": .bool(blocked),
                "freeLimit": .int(500),
                "premiumLimit": .int(1000),
            ]))
        }
    }

    private let channelId = "4611686022722355201"
    private let groupId = "4611686022722355202"

    private func peer(_ id: String, _ name: String, unit: String = "month", count: Int = 2) -> Value {
        .record([
            "id": .string(id),
            "avatar": .string("peer:" + id),
            "title": .string(name),
            "compactTitle": .string(name),
            "activity": ["unit": .string(unit), "count": .int(count)],
        ])
    }

    private func screen(_ stubs: Stubs, reason: String = "Join.ChannelsTooMuch") throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("InactiveChannelsUI/Sources/InactiveChannelsUI/Loom/channel.inactive.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("inactiveChannels.state") { _, _, update in
            stubs.update = update
            return { stubs.update = nil }
        }
        for name in ["inactiveChannels.upgrade", "inactiveChannels.leave", "ui.done"] {
            libraries.implementAction(name) { args, _ in stubs.calls.append((name, args)) }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["analytics"], .string("app.too_many_chats"))
        let environment = DefaultEnvironment(strings: [
            "InactiveChannels.Title": "Limit Reached",
            "InactiveChannels.OK": "Leave",
            "InactiveChannels.Header": "Inactive Chats",
            "InactiveChannels.InactiveWeek_other": "inactive for %d weeks",
            "InactiveChannels.InactiveMonth_other": "inactive for %d months",
            "InactiveChannels.InactiveYear_other": "inactive for %d years",
            reason: "Reason: " + reason,
        ])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["reason": .string(reason)], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, where matches: (Element) -> Bool) -> Element? {
        _ = runtime.flush()
        func visit(_ element: Element) -> Element? {
            if matches(element) { return element }
            for child in element.children {
                if let match = visit(child) { return match }
            }
            return nil
        }
        return visit(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(find(runtime) { $0.style.id == id })
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private func assertButton(_ runtime: LoomRuntime, title: String = "InactiveChannels.OK", enabled: Bool, file: StaticString = #filePath, line: UInt = #line) {
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string(title), "enabled": .bool(enabled)]), file: file, line: line)
    }

    func testLoadingAndEmptyList() throws {
        let stubs = Stubs()
        let runtime = try screen(stubs)
        try stubs.send(channels: .null)
        XCTAssertNotNil(find(runtime) { $0.style.id == "_id_loading" })
        XCTAssertNotNil(find(runtime) { $0.style.text == "Inactive Chats" })
        assertButton(runtime, enabled: false)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(stubs.calls.isEmpty)

        try stubs.send(channels: .list([]))
        XCTAssertNil(find(runtime) { $0.style.id == "_id_loading" })
        assertButton(runtime, title: "Modal.OK", enabled: true)
        XCTAssertNil(find(runtime) { $0.style.text == "Inactive Chats" })
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(stubs.calls.map(\.name), ["ui.done"])
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
        assertButton(runtime, title: "Modal.OK", enabled: false)
        try tap(runtime, "_id_premium")
        XCTAssertEqual(stubs.calls.map(\.name), ["ui.done"])
    }

    func testActivityStatusUpdatesForTheSamePeer() throws {
        let stubs = Stubs()
        let runtime = try screen(stubs)
        for (unit, count, expected) in [
            ("week", 0, "inactive for 0 weeks"), ("week", 1, "inactive for 1 weeks"), ("week", 4, "inactive for 4 weeks"),
            ("month", 1, "inactive for 1 months"), ("month", 11, "inactive for 11 months"),
            ("year", 1, "inactive for 1 years"), ("year", 2, "inactive for 2 years"),
        ] {
            try stubs.send(channels: .list([peer(channelId, "Channel", unit: unit, count: count)]))
            let row = try XCTUnwrap(find(runtime) { $0.style.id == "_id_peer_" + channelId })
            var text: [String] = []
            row.forEachDescendant { if $0.kind == .text { text.append($0.style.text) } }
            XCTAssertEqual(text, ["Channel", expected])
        }
    }

    func testSelectingAndDeselectingLeaveTargets() throws {
        let stubs = Stubs()
        let runtime = try screen(stubs)
        try stubs.send(channels: .list([peer(channelId, "Channel"), peer(groupId, "Group")]))
        assertButton(runtime, enabled: false)
        XCTAssertNotNil(find(runtime) { $0.style.text == "Inactive Chats" })
        XCTAssertNotNil(find(runtime) { $0.style.text == "inactive for 2 months" })
        XCTAssertNotNil(find(runtime) { $0.style.id == "_id_premium" })
        XCTAssertNil(find(runtime) { $0.style.id == "_id_text" })
        try tap(runtime, "_id_peer_" + groupId)
        try tap(runtime, "_id_peer_" + groupId)
        assertButton(runtime, enabled: false)
        try tap(runtime, "_id_peer_" + groupId)
        try tap(runtime, "_id_peer_" + channelId)
        assertButton(runtime, enabled: true)

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(runtime.value(of: "selected"), .list([.string(groupId), .string(channelId)]))
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(true))
        assertButton(runtime, enabled: false)
        XCTAssertEqual(stubs.calls.map(\.name), ["inactiveChannels.leave", "ui.done"])
        XCTAssertEqual(stubs.calls.first?.args, [
            .list([.string(groupId), .string(channelId)]), .string("Limit Reached"), .string("Group\nChannel"), .string("Leave"),
        ])
    }

    func testVisibilityChangeDropsHiddenSelectedPeer() throws {
        let stubs = Stubs()
        let runtime = try screen(stubs)
        let channel = peer(channelId, "Channel")
        try stubs.send(channels: .list([channel, peer(groupId, "Group")]))
        try tap(runtime, "_id_peer_" + groupId)
        try stubs.send(channels: .list([channel]))
        XCTAssertNil(find(runtime) { $0.style.id == "_id_peer_" + groupId })
        XCTAssertEqual(runtime.value(of: "selected"), .list([]))
        assertButton(runtime, enabled: false)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(stubs.calls.isEmpty)
    }

    func testPremiumUpsellKeepsTheScreenOpen() throws {
        let stubs = Stubs()
        let runtime = try screen(stubs)
        try stubs.send(channels: .null)
        try tap(runtime, "_id_premium")
        XCTAssertEqual(stubs.calls.map(\.name), ["inactiveChannels.upgrade"])
        XCTAssertEqual(runtime.value(of: "submitted"), .bool(false))
        XCTAssertNotNil(find(runtime) { $0.style.id == "_id_loading" })
    }

    func testPremiumMessageUsesReasonAndBlockedPremiumHidesTheCard() throws {
        for reason in ["Join.ChannelsTooMuch", "Create.ChannelsTooMuch", "Upgrade.ChannelsTooMuch", "Invite.ChannelsTooMuch"] {
            let stubs = Stubs()
            let runtime = try screen(stubs, reason: reason)
            try stubs.send(channels: .null, premium: true)
            XCTAssertNotNil(find(runtime) { $0.style.id == "_id_text" })
            XCTAssertNotNil(find(runtime) { $0.style.text == "Reason: " + reason })
            XCTAssertNil(find(runtime) { $0.style.id == "_id_premium" })

            try stubs.send(channels: .list([peer(channelId, "Channel")]), premium: true, blocked: true)
            XCTAssertNil(find(runtime) { $0.style.id == "_id_text" })
            XCTAssertNil(find(runtime) { $0.style.id == "_id_premium" })
            XCTAssertNotNil(find(runtime) { $0.style.id == "_id_peer_" + channelId })
        }
    }
}
