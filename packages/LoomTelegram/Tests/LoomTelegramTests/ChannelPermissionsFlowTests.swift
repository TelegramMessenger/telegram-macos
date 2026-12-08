import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChannelPermissionsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "WHAT CAN MEMBERS DO: one switch per right; the media row shows allowed/total, its switch flips all media rights and clicking the row reveals the media sub-rights (checkboxes)",
        "rights public groups can't change are disabled and explain why",
        "supergroups near the member limit (creator only): Convert to Broadcast Group",
        "paid messages (when available): the Charge Stars switch (500 by default) and the price slider, saved after 2 seconds",
        "slow mode steps Off..1h with the current value's text; in a basic group choosing one upgrades it first",
        "Do Not Restrict Boosters (when media/text is banned or slow mode is on) with the 1-5 boosts slider",
        "Removed Users with the count; EXCEPTIONS: Add Exception and one row per restricted member opening the restriction editor",
        "title Telegram.ChannelPermissionsController; analytics peer_info.permissions",
    ]

    private final class Stubs {
        var calls: [String] = []
    }

    private func perm(_ id: Int, _ kind: String, selected: Bool = true, enabled: Bool = true, reveal: Bool = false) -> Value {
        .record(["id": .string("perm.\(id)"), "kind": .string(kind), "selected": .bool(selected), "enabled": .bool(enabled), "reveal": .bool(reveal), "count": .string(reveal ? "3/9" : "")])
    }

    private func channel(slowMode: Int = 60, price: Value = .null, boosters: Value = .null, boostsVisible: Bool = true, paid: Bool = true, canConvert: Bool = true) -> Value {
        .record(["ready": .bool(true), "kind": .string("channel"), "permissions": .list([perm(1, "text"), perm(2, "pinMessages", enabled: false), perm(3, "media", reveal: true)]),
                 "mediaSub": .list([.record(["id": .string("perm.30"), "kind": .string("photos"), "selected": .bool(true)])]),
                 "gigagroup": .bool(false), "canConvert": .bool(canConvert), "maxMembers": .string("200,000"), "paidAvailable": .bool(paid), "price": price, "maxStars": .int(10000), "commission": .string("85%"),
                 "slowMode": .int(slowMode), "boosters": boosters, "boostsVisible": .bool(boostsVisible), "kicked": .string("4"),
                 "exceptions": .list([.record(["id": .string("7"), "title": .string("Bob"), "avatar": .string("peer:7"), "restrictions": .list(["media", "photos"]), "removing": .bool(false)])])])
    }

    private func runtime(_ stubs: Stubs, state: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("PeerModerationUI/Sources/PeerModerationUI/Loom/peer.permissions.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("permissions.state") { _, _, update in
            update(state)
            return {}
        }
        for name in ["openKicked", "convert", "addException"] {
            libraries.implementAction("permissions." + name) { _, _ in stubs.calls.append(name) }
        }
        for name in ["toggle", "openException", "setSlowMode", "setBoosters", "setPrice"] {
            libraries.implementAction("permissions." + name) { args, _ in stubs.calls.append(name + " " + (args.first.map { $0 == .null ? "nil" : $0.text } ?? "nil")) }
        }
        libraries.implement("permissions.usd") { args in .string("$" + args[0].text) }
        libraries.implementAction("ui.info") { args, _ in stubs.calls.append("info " + args[0].text) }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let binary = try XCTUnwrap(LoomScreenBuild.compile(file: path, prelude: prelude, libraries: libraries).binary)
        let document = try Document(data: binary)
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.permissions"))
        XCTAssertEqual(document.title, "Telegram.ChannelPermissionsController")
        let environment = DefaultEnvironment(strings: [
            "Channel.BanUser.PermissionSendMedia": "Media",
            "GroupPermission.NoSendMedia": "No media", "GroupPermission.NoPhotos": "No photos",
            "Channel.Permissions.SlowMode.Text.Selected": "Every %@",
            "Timer.Seconds_other": "%@ s", "Timer.Minutes_other": "%@ min",
            "Timer.Hours_other": "%@ h", "Timer.Days_other": "%@ d",
            "Timer.Weeks_other": "%@ wk", "Timer.Months_other": "%@ mo",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
    }

    func testSlowModeAndExceptionDescriptions() throws {
        let durations = [
            (0, "Channel.Permissions.SlowMode.Text.Off"), (30, "Every 30 s"),
            (119, "Every 1 min"), (3600, "Every 1 h"), (86400, "Every 1 d"),
            (2419199, "Every 3 wk"), (2419200, "Every 1 mo"),
        ]
        for (seconds, expected) in durations {
            let screen = try runtime(Stubs(), state: channel(slowMode: seconds))
            var texts: [String] = []
            screen.root.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
            XCTAssertTrue(texts.contains(expected), "\(texts)")
            XCTAssertTrue(texts.contains("No media, No photos"))
        }
    }

    func testRightsRevealAndRows() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, state: channel())
        try tap(runtime, "perm.1")
        try tap(runtime, "perm.2")
        XCTAssertNil(element(runtime, "perm.30"))
        try tap(runtime, "perm.3")
        XCTAssertNotNil(element(runtime, "perm.30"))
        try tap(runtime, "perm.30")
        try tap(runtime, "convert")
        try tap(runtime, "kicked")
        try tap(runtime, "addException")
        try tap(runtime, "7")
        XCTAssertEqual(stubs.calls, ["toggle perm.1", "info GroupPermission.NotAvailableInPublicGroups", "toggle perm.30", "convert", "openKicked", "addException", "openException 7"])
    }

    func testPermissionSwitchesPreserveBetaColorsAndPublicGroupWarning() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, state: channel())
        let editable = try XCTUnwrap(element(runtime, "perm.1.switch"))
        let restricted = try XCTUnwrap(element(runtime, "perm.2.switch"))
        let media = try XCTUnwrap(element(runtime, "perm.3.switch"))

        XCTAssertEqual(editable.style.tint, .token("accent"))
        XCTAssertEqual(editable.style.offTint, .token("red"))
        XCTAssertEqual(restricted.style.tint, .alpha(.token("accent"), 0.6))
        XCTAssertEqual(restricted.style.offTint, .alpha(.token("red"), 0.6))
        XCTAssertFalse(restricted.style.disabled)
        XCTAssertEqual(media.style.offTint, .token("red"))
        let mediaRow = try XCTUnwrap(element(runtime, "perm.3"))
        XCTAssertEqual(mediaRow.style.accessibilityLabel, "Media 3/9")
        XCTAssertEqual(mediaRow.style.accessibilityRole, "button")
        XCTAssertEqual(mediaRow.style.accessibilityValue, .string("VoiceOver.Common.Checked"))
        XCTAssertEqual(mediaRow.style.accessibilityAction, "VoiceOver.Common.Toggle")

        runtime.perform(action: try XCTUnwrap(restricted.style.onChange), on: restricted, arguments: [.bool(true)])
        runtime.perform(action: try XCTUnwrap(media.style.onChange), on: media, arguments: [.bool(true)])
        XCTAssertNil(element(runtime, "perm.30"))
        XCTAssertEqual(stubs.calls, ["info GroupPermission.NotAvailableInPublicGroups", "toggle perm.3"])
    }

    func testPaidSlowModeAndBoosters() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, state: channel())
        XCTAssertNil(element(runtime, "price"))
        try tap(runtime, "chargeStars")
        XCTAssertEqual(runtime.value(of: "price"), .int(500))
        XCTAssertNotNil(element(runtime, "price"))
        XCTAssertTrue(runtime.handle("update", [.string("price"), .double(0)]))
        XCTAssertTrue(runtime.handle("select", [.string("slowMode"), .int(4)]))
        try tap(runtime, "restrictBoosters")
        XCTAssertTrue(runtime.handle("select", [.string("boostCount"), .int(2)]))
        try tap(runtime, "restrictBoosters")
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["setPrice 500", "setPrice 1", "setSlowMode 300", "setBoosters 1", "setBoosters 3", "setBoosters nil"])
    }

    func testGroupHasSlowModeButNoChannelRows() throws {
        let stubs = Stubs()
        let runtime = try runtime(stubs, state: .record(["ready": .bool(true), "kind": .string("group"), "permissions": .list([perm(1, "text")]), "mediaSub": .list([]), "gigagroup": .bool(false), "canConvert": .bool(false), "paidAvailable": .bool(false), "boosters": .null, "boostsVisible": .bool(false), "exceptions": .list([]), "maxStars": .int(10000), "commission": .string("")]))
        XCTAssertNil(element(runtime, "kicked"))
        XCTAssertNil(element(runtime, "chargeStars"))
        XCTAssertNotNil(element(runtime, "addException"))
        XCTAssertTrue(runtime.handle("select", [.string("slowMode"), .int(1)]))
        _ = runtime.flush()
        XCTAssertEqual(stubs.calls, ["setSlowMode 10"])
    }
}
