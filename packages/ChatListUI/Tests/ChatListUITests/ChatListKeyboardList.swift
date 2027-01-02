import InputDataUI
import TelegramTheme
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import TelegramCore
import XCTest
@testable import ChatListUI

struct KeyboardList {
    let keys: [String], view: any LoomPageView, topInset: CGFloat
    var scroll: any LoomScrollMetrics { view.pageScroll! }
    init(selected: Int, height: CGFloat, topInset: CGFloat = 0, swipeable: Bool = false) throws {
        let keys = (1...30).map { "chat-\($0)" }; self.keys = keys; self.topInset = topInset
        let url = try XCTUnwrap(Bundle.module.url(forResource: "chatlist.list", withExtension: "loomb", subdirectory: "Loom"))
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        let rows: [Value] = keys.enumerated().map { i, key in .record(["id": .string(key), "kind": .string("chat"), "title": .string(key), "next": .string(i + 1 < keys.count ? keys[i + 1] : ""), "swipe": swipeable ? .record(["topic": true]) : .null]) }
        let sections = Value.record(["head": .list([.record(["id": .string("space"), "kind": .string("space")])]), "pinned": .list(Array(rows.prefix(2))), "rest": .list(Array(rows.dropFirst(2)))])
        var context = LoomUIContext(theme: .telegram(theme.colors, nextIcon: nil), localize: { $0 == "ChatList.Swiping.Mute" ? "Mute" : $0 }); context.libraries = LoomTelegramLibraries.registry()
        view = LoomPlatformView.openPage(document: document, context: context, initialState: ["rows": sections, "selected": .string(keys[selected - 1]), "spaceHeight": .double(Double(topInset)), "pixelScale": 2, "reduceMotion": false, "activeBids": .record(["items": .list([])])], frame: NSRect(x: 0, y: 0, width: 380, height: height), trust: .app)
        view.updateNow()
        XCTAssertEqual(try XCTUnwrap(view.pageScroll).contentSize.height, 30 * 70 + topInset)
    }
    func show(_ input: PeerInputActivity?, of peer: EnginePeer) {
        let activity = ChatListLoomRows.activityRecord(input.map { [PeerListState.InputActivities.Activity(peer, $0)] } ?? [], peerId: peer.id)
        let row = Value.record(["id": .string("chat-1"), "kind": .string("chat"), "title": .string("Upload"), "activity": activity.record, "typing": .string(activity.key), "next": .string("")])
        view.runtime.set("rows", .record(["head": .list([]), "pinned": .list([]), "rest": .list([row])]))
        view.updateNow()
    }
    func move(_ direction: Int, wraps: Bool) throws -> String {
        let selected = view.runtime.value(of: "selected")?.asString
        let key = try XCTUnwrap(ChatListKeyboardSelection.target(rows: keys, selected: selected, direction: direction, wraps: wraps).first)
        view.runtime.set("selected", .string(key))
        view.revealRow(key, within: ChatListLoomBody.rowScope, topInset: topInset)
        view.updateNow()
        return key
    }
    func scrollTo(_ offset: CGFloat) {
        view.scrollPage(to: offset, animated: false)
        view.updateNow()
    }
    func expectMove(_ direction: Int, wraps: Bool = true, to row: Int, offset: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try move(direction, wraps: wraps), "chat-\(row)", file: file, line: line)
        XCTAssertEqual(scroll.scrollOffset.y, offset, file: file, line: line)
    }
    func expectReveal(_ row: Int, after previous: Int? = nil, offset: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        view.revealRow("chat-\(row)", within: ChatListLoomBody.rowScope, topInset: topInset, direction: previous.map { row > $0 ? 1 : -1 }, previous: previous.map { "chat-\($0)" })
        view.updateNow()
        XCTAssertEqual(scroll.scrollOffset.y, offset, file: file, line: line)
    }
}
