import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-147):
// - modal 350x360 titled GroupPermission.Title with a close button, Apply as the only button and Return as Apply; analytics screen peer_info.permissions.exception with the captured restricting context
// - state source: chat and member peer views plus the exception author (RestrictedLoomLibrary restricted.state); nothing is shown while the chat has no default banned rights or the member is unknown
// - member row with avatar, title and presence status (bot / recently when there is no presence)
// - one switch per allGroupPermissionList right: on when allowed by the chat defaults and not banned in the current flags; rights banned by the chat defaults are disabled
// - the media right shows allowed/total media sub-rights; tapping its row expands the media sub-rights, its switch toggles the right
// - tapping a right row or a media sub-right toggles it together with groupPermissionDependencies
// - tapping a right disabled by the chat defaults shows the group/channel ExceptionDisabledOption toast
// - current flags: edited flags, else the exception's flags, else the chat defaults; current expiry: edited, else the exception's untilDate, else forever
// - Duration row shows Timer.Forever for 0 or Int32.max, otherwise the remaining interval; tapping it offers 1 day, 7 days, 30 days and Channel.BanForever, setting reference + interval or forever
// - with an existing exception and a known author: Delete Exception row (returns zero rights and untilDate 0, then closes) and the GroupPermission.AddedInfo footer
// - Apply closes and resolves rights: flags normalised by completeRights (no banReadMessages, gif-related rights follow banSendGifs) and unioned with the chat defaults
// - Apply with an existing exception submits only when the completed flags or the expiry differ from the exception
// - Apply without an exception submits defaults/forever when unedited, and closes without submitting when the effective flags are empty
// - Apply submits at most once

final class RestrictedFlowTests: XCTestCase {
    private let text = 1 << 1
    private let media = 1 << 2
    private let links = 1 << 3
    private let photos = 1 << 4
    private let voice = 1 << 5
    private let gifs = 1 << 6
    private let related = 1 << 7
    private let forever = 2_147_483_647
    private let reference = 1_800_000_000

    private struct Flow {
        let runtime: LoomRuntime
        let readCalls: () -> [(name: String, args: [Value])]

        func element(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func changeSwitch(_ id: String, to value: Bool) throws {
            let element = try XCTUnwrap(element("toggle_" + id))
            runtime.perform(action: try XCTUnwrap(element.style.onChange), on: element, arguments: [.bool(value)])
            _ = runtime.flush()
        }

        func texts(_ id: String? = nil) -> [String] {
            var root: Element? = runtime.root
            if let id { root = element(id) }
            guard let start = root else { return [] }
            var out: [String] = []
            func visit(_ e: Element) {
                if e.kind == .text { out.append(e.style.spans == .null ? e.style.text : LoomSpans.plainText(e.style.spans)) }
                e.children.forEach(visit)
            }
            visit(start)
            return out
        }

        func send(_ event: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(event, args))
            _ = runtime.flush()
        }
    }

    private func flow(initialFlags: Int? = nil, until: Int? = nil, authorVisible: Bool = false, defaults: Int? = nil, available: Bool = true) throws -> Flow {
        let defaults = defaults ?? voice
        let libraries = LoomTelegramLibraries.registry()
        var calls: [(String, [Value])] = []
        func right(_ id: String, _ mask: Int) -> Value {
            .record(["id": .string(id), "kind": .string(id), "mask": .int(mask), "enabled": .bool(defaults & mask == 0), "media": .bool(mask == media)])
        }
        libraries.implementSource("restricted.state") { _, _, update in
            update(available ? .record([
                "available": .bool(true),
                "member": .record(["title": .string("Member"), "avatar": .string("peer:1"), "presence": .string("Online"), "isBot": .bool(false), "statusColor": .string("accent")]),
                "rights": .list([right("text", self.text), right("media", self.media)]),
                "mediaRights": .list([right("links", self.links), right("photos", self.photos), right("voice", self.voice), right("gifs", self.gifs)]),
                "defaults": .int(defaults),
                "initialFlags": .int(initialFlags ?? defaults),
                "initialUntil": .int(until ?? self.forever),
                "hasException": .bool(initialFlags != nil),
                "submitUnedited": .bool(initialFlags == nil),
                "attribution": authorVisible ? .record(["author": .string("Admin"), "date": .string("yesterday")]) : .null,
                "isGroup": .bool(true),
                "reference": .int(self.reference),
            ]) : .record(["available": .bool(false)]))
            return {}
        }
        libraries.implement("restricted.isBanned") { args in
            let mask = args[1].asInt ?? 0
            return .bool((args[0].asInt ?? 0) & mask == mask)
        }
        libraries.implement("restricted.toggle") { args in
            let initial = args[0].asInt ?? 0
            let right = args[1].asInt ?? 0
            let dependencies = right == self.links ? self.text : (right == self.media ? self.links | self.photos | self.voice | self.gifs : 0)
            let mask = right | dependencies
            return .int(args[2].isTruthy ? initial & ~mask : initial | mask)
        }
        libraries.implement("restricted.normalize") { args in
            let flags = args[0].asInt ?? 0
            let completed = flags & self.gifs == 0 ? flags & ~self.related : flags | self.related
            return .record(["completed": .int(completed), "effective": .int(completed | (args[1].asInt ?? 0))])
        }
        libraries.implement("restricted.interval") { args in .record(["unit": "seconds", "count": args[0]]) }
        for name in ["ui.menu", "ui.toast", "ui.done"] {
            libraries.implementAction(name) { args, _ in calls.append((name, args)) }
        }

        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let url = packages.appendingPathComponent("PeerModerationUI/Sources/PeerModerationUI/Loom/peer.restricted.loom")
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let binary = try XCTUnwrap(LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary)
        let document = try Document(data: binary)
        XCTAssertEqual(document.title, "GroupPermission.Title")
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["button"], .string("Modal.Apply"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.permissions.exception"))
        XCTAssertEqual(document.meta["closeButton"]?.isTruthy, true)
        let environment = DefaultEnvironment(strings: [
            "GroupPermission.AddedInfo": "Exception added by %@ %@",
            "Channel.Exception.DisabledOption.Group": "Disabled for everyone",
            "Channel.BanUser.PermissionSendMedia": "Media",
            "Timer.Seconds_other": "seconds: %@",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return Flow(runtime: runtime, readCalls: { calls })
    }

    func testMediaRowExpandsAndSwitchChangesRightsWithoutExpanding() throws {
        let screen = try flow()
        XCTAssertNil(screen.element("links"))
        let toggle = try XCTUnwrap(screen.element("toggle_media"))
        XCTAssertEqual(toggle.style.offTint, ColorRef(.string("red")))
        XCTAssertEqual(toggle.style.disabledTint, ColorRef(.string("secondary@0.6")))
        try screen.tap("media")
        XCTAssertNotNil(screen.element("links"))
        XCTAssertEqual(screen.runtime.value(of: "mediaExpanded"), .bool(true))
        XCTAssertEqual(screen.runtime.value(of: "editedFlags"), .null)

        try screen.tap("links")
        XCTAssertEqual(screen.runtime.value(of: "editedFlags"), .int(voice | text | links))
        try screen.tap("voice")
        XCTAssertEqual(screen.readCalls().map(\.name), ["ui.toast"])
        XCTAssertEqual(screen.readCalls().last?.args, [.string("Disabled for everyone")])

        try screen.changeSwitch("media", to: false)
        XCTAssertEqual(screen.runtime.value(of: "mediaExpanded"), .bool(true))
        XCTAssertEqual(screen.runtime.value(of: "editedFlags"), .int(voice | text | media | links | photos | gifs))
        try screen.tap("media")
        XCTAssertNil(screen.element("links"))

        screen.send("primary")
        XCTAssertEqual(screen.readCalls().last?.args, [.record(["flags": .int(voice | text | media | links | photos | gifs | related), "until": .int(forever)])])
        XCTAssertEqual(screen.runtime.value(of: "finished"), .bool(true))
        screen.send("primary")
        XCTAssertEqual(screen.readCalls().map(\.name), ["ui.toast", "ui.done"])
    }

    func testDurationMenuAndApply() throws {
        let screen = try flow(initialFlags: photos, authorVisible: true)
        try screen.tap("timeout")
        XCTAssertEqual(screen.readCalls().map(\.name), ["ui.menu"])
        XCTAssertEqual(screen.readCalls().last?.args.first, .string("durationPicked"))
        let items = LoomMenuItem.parse(try XCTUnwrap(screen.readCalls().last?.args.last))
        XCTAssertEqual(items.map(\.reply), [86_400, 604_800, 2_592_000, forever].map(Value.int))
        XCTAssertEqual(items.prefix(3).map(\.title), ["seconds: 86400", "seconds: 604800", "seconds: 2592000"])

        screen.send("durationPicked", [.int(17)])
        XCTAssertEqual(screen.runtime.value(of: "editedUntil"), .null)
        screen.send("durationPicked", [.int(forever)])
        XCTAssertEqual(screen.runtime.value(of: "editedUntil"), .int(forever))
        screen.send("durationPicked", [.int(604_800)])
        XCTAssertEqual(screen.runtime.value(of: "editedUntil"), .int(reference + 604_800))
        screen.send("primary")
        XCTAssertEqual(screen.readCalls().last?.args, [.record(["flags": .int(photos | voice), "until": .int(reference + 604_800)])])
    }

    func testDeleteRequiresKnownAuthorAndReturnsZeroRights() throws {
        let known = try flow(initialFlags: photos, authorVisible: true)
        try known.tap("delete")
        XCTAssertEqual(known.readCalls().map(\.name), ["ui.done"])
        XCTAssertEqual(known.readCalls().last?.args, [.record(["flags": .int(0), "until": .int(0)])])
        XCTAssertEqual(known.runtime.value(of: "finished"), .bool(true))
        known.send("primary")
        XCTAssertEqual(known.readCalls().map(\.name), ["ui.done"])

        let unknown = try flow(initialFlags: photos)
        XCTAssertNil(unknown.element("delete"))
        XCTAssertNotNil(unknown.element("timeout"))
    }

    func testApplyWithoutEditsPreservesLegacyNoOpRules() throws {
        let existing = try flow(initialFlags: photos, until: 0)
        existing.send("primary")
        XCTAssertEqual(existing.readCalls().map(\.name), ["ui.done"])
        XCTAssertEqual(existing.readCalls().last?.args, [])

        let newWithDefaults = try flow()
        newWithDefaults.send("primary")
        XCTAssertEqual(newWithDefaults.readCalls().last?.args, [.record(["flags": .int(voice), "until": .int(forever)])])

        let newWithoutDefaults = try flow(defaults: 0)
        newWithoutDefaults.send("primary")
        XCTAssertEqual(newWithoutDefaults.readCalls().last?.args, [])

        let unavailable = try flow(available: false)
        XCTAssertNil(unavailable.element("timeout"))
        unavailable.send("primary")
        XCTAssertEqual(unavailable.readCalls().last?.args, [])
    }

    func testMemberDurationMediaCountAndAddedInfoAreShown() throws {
        let screen = try flow(initialFlags: photos, until: reference + 3600, authorVisible: true)
        let all = screen.texts()
        XCTAssertTrue(all.contains("Member"))
        XCTAssertTrue(all.contains("Online"))
        XCTAssertTrue(all.contains("Exception added by Admin yesterday"))
        XCTAssertEqual(screen.texts("timeout"), ["GroupPermission.Duration", "seconds: 3600"])
        XCTAssertEqual(screen.texts("media"), ["Media 3/4"])
        try screen.tap("media")
        try screen.tap("links")
        XCTAssertEqual(screen.texts("media"), ["Media 2/4"])

        let fresh = try flow()
        XCTAssertEqual(fresh.texts("timeout"), ["GroupPermission.Duration", "Timer.Forever"])
        XCTAssertFalse(fresh.texts().contains("Exception added by Admin yesterday"))
        let zero = try flow(initialFlags: photos, until: 0)
        XCTAssertEqual(zero.texts("timeout"), ["GroupPermission.Duration", "Timer.Forever"])
    }

    func testTappingARightRowTogglesItAndDefaultBannedRightsExplain() throws {
        let screen = try flow()
        try screen.tap("text")
        XCTAssertEqual(screen.runtime.value(of: "editedFlags"), .int(voice | text))
        try screen.tap("text")
        XCTAssertEqual(screen.runtime.value(of: "editedFlags"), .int(voice))
        XCTAssertTrue(screen.readCalls().isEmpty)

        let locked = try flow(defaults: text)
        try locked.tap("text")
        XCTAssertEqual(locked.readCalls().map(\.name), ["ui.toast"])
        XCTAssertEqual(locked.readCalls().last?.args, [.string("Disabled for everyone")])
        XCTAssertEqual(locked.runtime.value(of: "editedFlags"), .null)
    }

    func testApplyAfterEditsBackToTheExceptionSubmitsNothing() throws {
        let screen = try flow(initialFlags: photos)
        try screen.tap("media")
        try screen.tap("photos")
        XCTAssertEqual(screen.runtime.value(of: "editedFlags"), .int(0))
        try screen.tap("photos")
        XCTAssertEqual(screen.runtime.value(of: "editedFlags"), .int(photos))
        screen.send("primary")
        XCTAssertEqual(screen.readCalls().map(\.name), ["ui.done"])
        XCTAssertEqual(screen.readCalls().last?.args, [])
    }
}
