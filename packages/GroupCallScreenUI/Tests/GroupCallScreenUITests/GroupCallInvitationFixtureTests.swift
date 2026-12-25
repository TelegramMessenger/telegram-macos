import Foundation
import ColorPalette
import FeatureNavigation
import LoomCompiler
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramCore
import XCTest
@testable import GroupCallScreenUI

final class GroupCallInvitationFixtureTests: XCTestCase {
    private static let prelude = Result { try LoomCompiler.PreparedPrelude(LoomPrelude.telegram) }
    private let accountPeerId = GroupCallInvitationScenarios.id(1)

    override func setUp() { super.setUp(); _ = GroupCallInvitationScenarios.installTheme }

    private struct Field: Decodable {
        let value: AnyHashable

        init(from decoder: Decoder) throws {
            let box = try decoder.singleValueContainer()
            if let flag = try? box.decode(Bool.self) {
                value = flag
            } else if let number = try? box.decode(Int.self) {
                value = number
            } else if let text = try? box.decode(String.self) {
                value = text
            } else {
                value = try box.decode([Field].self).map(\.value)
            }
        }
    }

    private func recorded() throws -> [String: [[String: AnyHashable]]] {
        try JSONDecoder().decode([String: [[String: Field]]].self, from: Data(contentsOf: GroupCallInvitationScenarios.fixture)).mapValues { $0.map { $0.mapValues(\.value) } }
    }

    private func presenceStatus(_ presence: PeerPresence?) -> (text: String, accent: Bool)? {
        (presence as? TelegramUserPresence).map { guard case let .present(until) = $0.status else { return ("recently", false) }; return ("until \(until)", until % 2 == 1) }
    }
    private func peerRow(_ peer: Peer, presence: PeerPresence?, rowId: String, enabled: Bool, ignoreStatus: Bool, selectLeft: Bool, passLeft: Bool, actions: [Value]) -> Value {
        let st = presenceStatus(presence)
        return .record(["id": .string(rowId), "kind": .string("peer"), "peerId": .string(String(peer.id.toInt64())), "title": .string(peer.displayTitle), "shortTitle": .string(peer.compactDisplayTitle), "avatar": .string("peer:\(peer.id.toInt64())"), "enabled": .bool(enabled), "presence": st.map { .string($0.text) } ?? .null, "presenceAccent": .bool(st?.accent == true), "bot": .bool(peer.isBot), "channel": .bool(peer.isChannel), "group": .bool(peer.isGroup || peer.isSupergroup), "account": .bool(peer.id == accountPeerId), "ignoreStatus": .bool(ignoreStatus), "selectLeft": .bool(selectLeft), "passLeft": .bool(passLeft), "actions": .list(actions)])
    }
    private func record(_ facts: GroupCallInvitationFacts, visibility: FeatureHiddenChatsVisibility = GroupCallInvitationScenarios.visibility) -> Value {
        let p = facts.pickerFacts(); var rec = p.fields; rec["request"] = .string(p.request)
        rec["icons"] = .record(p.icons.keys.reduce(into: [:]) { $0[$1] = .record(["name": .string("icon:\($1)"), "width": .double(20), "height": .double(18)]) })
        for (k, rows) in p.groups {
            let visible = rows.filter { (!visibility.isPrivate && visibility.hiddenPeerIds.isEmpty) || visibility.allowsActivity(from: $0.peer.id) }
            rec[k] = .list(visible.map { r in
                var f: [String: Value] = r.flags.mapValues { .bool($0) }
                f["row"] = peerRow(r.peer, presence: r.presence, rowId: "peer:\(r.peer.id.toInt64())", enabled: true, ignoreStatus: false, selectLeft: false, passLeft: false, actions: [])
                return .record(f)
            })
        }
        return .record(["ready": .bool(true), "revision": .int(0), "items": .list([]), "facts": .record(rec)])
    }

    private func open(_ list: Value) throws -> LoomRuntime {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        var file = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { file.deleteLastPathComponent() }
        file.appendPathComponent("FeatureScreensUI/Sources/FeatureScreensUI/Loom/app.peer_picker.loom")
        let compiled = try LoomScreenBuild.compile(file: file, prelude: Self.prelude.get(), libraries: LoomTelegramLibraries.registry())
        let runtime = LoomRuntime(document: try Document(data: XCTUnwrap(compiled.binary)), lazy: false, libraries: libraries, trust: .app)
        runtime.set("initData", .record(["ready": true, "selected": .list([]), "limit": .int(5), "okTitle": "Send"]))
        runtime.set("list", list)
        runtime.activateSources()
        _ = runtime.handle("change", [.string("initData")])
        _ = runtime.handle("change", [.string("list")])
        _ = runtime.flush()
        return runtime
    }

    private func items(_ runtime: LoomRuntime) throws -> [LoomRecord] {
        guard case let .record(list)? = runtime.value(of: "list") else { return [] }
        return try XCTUnwrap(list["items"]?.asList).map { value in
            guard case let .record(item) = value else { return [:] }
            return item
        }
    }

    private func row(_ item: LoomRecord) -> [String: AnyHashable] {
        func flag(_ name: String) -> Bool { item[name]?.isTruthy == true }
        let kind = item["kind"]?.text ?? ""
        switch kind {
        case "actionButton":
            return ["kind": kind, "title": item["title"]?.text ?? "", "link": Int(item["id"]?.text.split(separator: ":").last ?? "") ?? -1, "closes": flag("closes")]
        case "separator":
            return ["kind": kind, "title": item["title"]?.text ?? ""]
        case "peer":
            let actions = (item["actions"]?.asList ?? []).map { action -> String in
                guard case let .record(action) = action else { return "" }
                return "\(action["id"]?.text ?? ""):\(action["label"]?.text ?? "")"
            }
            return ["kind": kind, "peerId": item["peerId"]?.text ?? "", "enabled": flag("enabled"), "presence": item["presence"].map { $0 != .null } ?? false, "ignoreStatus": flag("ignoreStatus"),
                    "selectLeft": flag("selectLeft"), "passLeft": flag("passLeft"), "actions": actions]
        default:
            return ["kind": kind]
        }
    }

    func testTheDocumentComposesTheRecordedRows() throws {
        let recorded = try recorded()
        let scenarios = GroupCallInvitationScenarios.all
        XCTAssertEqual(Set(recorded.keys), Set(scenarios.map(\.name)))
        for (name, facts) in scenarios {
            let runtime = try open(record(facts))
            let items = try items(runtime)
            XCTAssertEqual(items.map(row), try XCTUnwrap(recorded[name]).filter { $0["kind"] as? String != "outsiders" }, name)
            XCTAssertEqual(Set(items.map { $0["id"]?.text }).count, items.count, "\(name): row ids")
            let everyone = facts.members + facts.people + facts.global
            var section = ""
            for item in items {
                switch item["kind"]?.text {
                case "separator":
                    section = item["title"]?.text ?? ""
                case "peer":
                    let peer = try XCTUnwrap(everyone.first { String($0.peer.id.toInt64()) == item["peerId"]?.text }).peer
                    let presence = facts.kind == .add && section != "VoiceChat.Invite.GlobalSearch" ? (facts.members + facts.people).first { $0.peer.id == peer.id }?.presence : nil
                    let expected = peerRow(peer, presence: presence, rowId: item["id"]?.text ?? "", enabled: !facts.invited.contains(peer.id), ignoreStatus: facts.kind == .invite, selectLeft: true, passLeft: true, actions: item["actions"]?.asList ?? [])
                    XCTAssertEqual(Value.record(item), expected, name)
                case "actionButton":
                    XCTAssertEqual(item["icon"]?.text, ["VoiceChat.Invite.CopyInviteLink": "icon:link", "VoiceChat.Invite.CopyListenersLink": "icon:listener", "VoiceChat.Invite.CopySpeakersLink": "icon:speaker"][item["title"]?.text ?? ""], name)
                    XCTAssertEqual(item["iconWidth"]?.asDouble, 20, name); XCTAssertEqual(item["iconHeight"]?.asDouble, 18, name)
                    XCTAssertEqual(item["color"]?.text, LoomColorHex.clampedSRGB(dayClassicPalette.accent, omittingOpaqueAlpha: true), name)
                default: break
                }
            }
        }
    }

    func testAPersonWhoAppearsTwiceInASectionKeepsTwoRows() throws {
        let twice = GroupCallInvitationPerson(peer: GroupCallInvitationScenarios.user(20, "Secret"))
        let other = GroupCallInvitationPerson(peer: GroupCallInvitationScenarios.user(21, "Other"))
        for kind in [GroupCallInvitationFacts.Kind.add, .invite] {
            var facts = GroupCallInvitationFacts(kind: kind, people: [twice, other, twice], canAddMembers: true)
            if kind == .add {
                facts.members = [other, other]
                facts.people = [twice, twice]
            }
            let items = try items(open(record(facts))).filter { $0["kind"]?.text == "peer" }
            XCTAssertEqual(items.compactMap { $0["peerId"]?.text }, kind == .add ? ["21", "21", "20", "20"] : ["20", "21", "20"])
            XCTAssertEqual(Set(items.map { $0["id"]?.text }).count, items.count)
        }
    }

    func testSwiftDecidesHowManyLinksThereAre() throws {
        let recorded = try recorded()
        for (name, facts) in GroupCallInvitationScenarios.all {
            let rows = try XCTUnwrap(recorded[name])
            if facts.request.isEmpty { XCTAssertEqual(facts.rights.linkCount(facts.kind), rows.filter { $0["kind"] as? String == "actionButton" }.count, name) }
        }
    }

    func testHiddenChatsNeverReachTheDocument() throws {
        let hidden = GroupCallInvitationScenarios.hidden.map { String($0.toInt64()) }
        var shownWithoutTheFilter: Set<String> = []
        func ids(_ value: Value) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: ["text": value.text]), as: UTF8.self) }
        for (name, facts) in GroupCallInvitationScenarios.all {
            let text = try ids(record(facts))
            for id in hidden { XCTAssertFalse(text.contains("peer:\(id)") || text.contains("peerId: \(id)"), "\(name): \(id)") }
            let open = try ids(record(facts, visibility: .unfiltered))
            shownWithoutTheFilter.formUnion(hidden.filter { open.contains("peer:\($0)") })
        }
        XCTAssertEqual(shownWithoutTheFilter, Set(hidden), "the scenarios hold a hidden member, contact and global result")
    }

    func testALongContactListComposesEveryRowOnce() throws {
        var facts = GroupCallInvitationFacts(kind: .add, canAddMembers: true)
        facts.people = (0..<3000).map { GroupCallInvitationPerson(peer: GroupCallInvitationScenarios.user(1000 + Int64($0), "Person")) }
        facts.members = (0..<200).map { GroupCallInvitationPerson(peer: GroupCallInvitationScenarios.user(1000 + Int64($0), "Person")) }
        let ids = try items(open(record(facts))).filter { $0["kind"]?.text == "peer" }.map { $0["peerId"]?.text }
        XCTAssertEqual(ids.count, 3000)
        XCTAssertEqual(Set(ids).count, 3000)
    }
}
