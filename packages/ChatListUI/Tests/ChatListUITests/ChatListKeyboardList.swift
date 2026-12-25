import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramCore
import XCTest
@testable import ChatListUI

extension Element {
    var keyframed: [Element] { children.flatMap { ($0.style.keyframes != nil ? [$0] : []) + $0.keyframed } }
}

struct KeyboardList {
    let keys: [String], view: LoomView, scroll: Element, topInset: CGFloat
    init(selected: Int, height: CGFloat, topInset: CGFloat = 0, swipeable: Bool = false) throws {
        let keys = (1...30).map { "chat-\($0)" }; self.keys = keys; self.topInset = topInset
        let url = try XCTUnwrap(Bundle.module.url(forResource: "chatlist.list", withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        let rows: [Value] = keys.enumerated().map { i, key in .record(["id": .string(key), "kind": .string("chat"), "title": .string(key), "next": .string(i + 1 < keys.count ? keys[i + 1] : ""), "swipe": swipeable ? .record(["topic": true]) : .null]) }
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chats.dialogRows") { _, _, update in update(.record(["head": .list([.record(["id": .string("space"), "kind": .string("space")])]), "pinned": .list(Array(rows.prefix(2))), "rest": .list(Array(rows.dropFirst(2)))])); return {} }
        var context = LoomUIContext(theme: .light, localize: { $0 == "ChatList.Swiping.Mute" ? "Mute" : $0 }); context.libraries = libraries
        view = LoomView(document: document, context: context, initialState: ["selected": .string(keys[selected - 1]), "spaceHeight": .double(Double(topInset))], frame: NSRect(x: 0, y: 0, width: 380, height: height), trust: .app)
        view.hostedViewsFollowScroll = true; view.updateNow()
        scroll = try XCTUnwrap(view.firstScroll()); XCTAssertEqual(scroll.contentSize.height, 30 * 70 + topInset)
    }
    func show(_ input: PeerInputActivity?, of peer: Peer) {
        let activity = ChatListLoomRows.activityRecord(input.map { [PeerListState.InputActivities.Activity(peer, $0)] } ?? [], peerId: peer.id)
        let row = Value.record(["id": .string("chat-1"), "kind": .string("chat"), "title": .string("Upload"), "activity": activity.record, "typing": .string(activity.key), "next": .string("")])
        view.runtime.set("rows", .record(["head": .list([]), "pinned": .list([]), "rest": .list([row])]))
        view.updateNow()
    }
    func move(_ direction: Int, wraps: Bool) throws -> String {
        let key = ChatListKeyboardSelection.move(rows: keys, selected: view.runtime.value(of: "selected")?.asString, direction: direction, wraps: wraps, in: view, topInset: topInset) { view.runtime.set("selected", .string($0)); return $0 }
        view.updateNow(); return try XCTUnwrap(key)
    }
}
