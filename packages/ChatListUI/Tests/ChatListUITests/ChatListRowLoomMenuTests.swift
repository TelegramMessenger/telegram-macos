import XCTest
import LoomAppKit; import FoundationUtils; import Colors
import LocalAnimations
import InlineStickerLayer
import InputDataUI
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import TelegramCore
import Postbox
@testable import ChatListUI

final class ChatListRowLoomMenuTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }

    private func soundMenu(_ log: @escaping (String) -> Void) -> ContextMenuItem {
        let sound = ContextMenuItem("Sound", itemImage: MenuAnimation.menu_music.rawValue)
        let list = LoomMenuHost()
        list.items.append(ContextMenuItem("Default", handler: { log("pick Default") }, hover: { log("hover Default") }, state: .on))
        list.items.append(ContextMenuItem.separator())
        list.items.append(ContextMenuItem("Note", handler: { log("pick Note") }, hover: { log("hover Note") }))
        sound.documentSubmenu = list
        return sound
    }

    private func folderItem(_ log: @escaping (String) -> Void) -> ContextMenuItem {
        let spans: Value = .list([
            .record(["text": "🎉", "emoji": "42:still", "color": "#ff0000ff"]),
            .record(["text": " Party", "color": "#ff0000ff"])
        ])
        let item = ContextMenuItem("🎉 Party", handler: { log("pick Party") }, state: .on, itemImage: MenuAnimation.menu_add_to_folder.rawValue, titleSpans: spans)
        item.isEnabled = false
        return item
    }

    func testRowMenuBecomesRecordsWithSubmenusHoversAndRichTitles() throws {
        var log: [String] = []
        let folders = ContextMenuItem("Add to Folder", itemImage: MenuAnimation.menu_add_to_folder.rawValue)
        let folderList = LoomMenuHost()
        folderList.items.append(folderItem { log.append($0) })
        folders.documentSubmenu = folderList
        let items = [ContextMenuItem("Pin", handler: { log.append("pick Pin") }, itemImage: MenuAnimation.menu_pin.rawValue), soundMenu { log.append($0) }, folders, ContextMenuItem.separator(), ContextMenuItem("Delete", handler: { log.append("pick Delete") }, destructive: true, itemImage: MenuAnimation.menu_delete.rawValue)]
        let menu = ChatListRowLoomMenu()
        let records = try XCTUnwrap(menu.records(items)?.asList)
        XCTAssertEqual(records.count, 5)
        XCTAssertEqual(field(records[0], "icon"), .string(MenuAnimation.menu_pin.rawValue))
        XCTAssertEqual(field(records[0], "id"), .int(0))
        XCTAssertEqual(field(records[3], "separator"), .bool(true))
        XCTAssertEqual(field(records[4], "destructive"), .bool(true))

        let sounds = try XCTUnwrap(field(records[1], "items")?.asList)
        XCTAssertNil(field(records[1], "id"))
        XCTAssertEqual(sounds.map { field($0, "hover") }, [.bool(true), nil, .bool(true)])
        XCTAssertEqual(sounds.map { field($0, "checked") }, [.bool(true), nil, .bool(false)])
        XCTAssertEqual(field(sounds[0], "id"), .int(1))
        XCTAssertEqual(field(sounds[2], "id"), .int(2))

        let folder = try XCTUnwrap(field(records[2], "items")?.asList?.first)
        XCTAssertEqual(field(folder, "title"), .string("🎉 Party"))
        XCTAssertEqual(field(folder, "enabled"), .bool(false))
        XCTAssertEqual(field(folder, "checked"), .bool(true))
        let spans = try XCTUnwrap(field(folder, "spans")?.asList)
        XCTAssertEqual(spans.count, 2)
        XCTAssertEqual(field(spans[0], "text"), .string("🎉"))
        XCTAssertEqual(field(spans[0], "emoji"), .string("42:still"))
        XCTAssertEqual(field(spans[1], "text"), .string(" Party"))
        XCTAssertNil(field(spans[1], "emoji"))
        XCTAssertEqual(field(spans[1], "color"), .string("#ff0000ff"))
        XCTAssertNil(field(spans[1], "weight"))

        menu.hover(.int(2))
        menu.hover(.int(1))
        menu.hover(.int(0))
        XCTAssertEqual(log, ["hover Note", "hover Default"])
        menu.pick(.int(2))
        menu.pick(.int(0))
        XCTAssertEqual(log, ["hover Note", "hover Default", "pick Note"])
    }

    func testUnmuteWithSoundSubmenuStaysPickable() throws {
        var log: [String] = []
        let unmute = ContextMenuItem("Unmute", handler: { log.append("pick Unmute") }, itemImage: MenuAnimation.menu_unmuted.rawValue)
        let submenu = LoomMenuHost()
        submenu.items.append(soundMenu { log.append($0) })
        unmute.documentSubmenu = submenu
        let menu = ChatListRowLoomMenu()
        let records = try XCTUnwrap(menu.records([unmute]))
        let record = try XCTUnwrap(records.asList?.first)
        let id = try XCTUnwrap(field(record, "id"))
        XCTAssertNil(field(record, "hover"))
        let sound = try XCTUnwrap(field(record, "items")?.asList?.first)
        XCTAssertNil(field(sound, "id"))

        let parsed = try XCTUnwrap(LoomMenuItem.parse(records).first)
        XCTAssertTrue(parsed.picksWithSubmenu)
        XCTAssertFalse(try XCTUnwrap(parsed.submenu.first).picksWithSubmenu)
        let (entries, leaves) = LoomMenuDocument.entries([parsed], hasIcon: { _ in true })
        XCTAssertTrue(entries[0].picksWithSubmenu)
        XCTAssertFalse(entries[0].submenu[0].picksWithSubmenu)
        let pick = try XCTUnwrap(field(entries[0].data, "pick")?.asInt)
        XCTAssertEqual(leaves[pick].reply, id)

        menu.pick(id)
        XCTAssertEqual(log, ["pick Unmute"])
    }

    func testUnsupportedMenuRecordsAreRejected() {
        let menu = ChatListRowLoomMenu()
        XCTAssertNil(menu.records([ContextMenuItem("Locked", locked: true)]))
        XCTAssertNil(menu.records([ContextMenuItem("Wide", removeTail: false)]))
        let keyed = menu.records([ContextMenuItem("Copy", keyEquivalent: .cmdc), ContextMenuItem("Info", removeTail: false, overrideWidth: 240)])?.asList
        XCTAssertEqual(keyed.map { $0.map { field($0, "key") } }, [.string("⌘C"), nil])
        XCTAssertEqual(keyed.map { $0.map { field($0, "wrap") } }, [nil, .int(240)])
        XCTAssertNil(menu.records([ContextMenuItem("Image", image: LoomImage(size: NSSize(width: 18, height: 18)))]))
        let parent = ContextMenuItem("More")
        let sub = LoomMenuHost()
        sub.items.append(ContextMenuItem("Locked", locked: true))
        parent.documentSubmenu = sub
        XCTAssertNil(menu.records([ContextMenuItem("Fine"), parent]))
        XCTAssertNotNil(menu.records([ContextMenuItem("Fine")]))
        XCTAssertNil(menu.bridge.rejection)
        XCTAssertNil(menu.records([ContextMenuItem("Fine"), parent]))
        XCTAssertEqual(menu.bridge.rejection, "Locked: locked")
    }

    func testBoldRunsCarryTheirWeight() throws {
        let item = ContextMenuItem("Bold plain", titleSpans: .list([.record(["text": "Bold", "weight": "semibold"]), .record(["text": " plain"])]))
        let record = try XCTUnwrap(ChatListRowLoomMenu().records([item])?.asList?.first)
        let spans = try XCTUnwrap(field(record, "spans")?.asList)
        XCTAssertEqual(spans.map { field($0, "weight") }, [.string("semibold"), nil])
    }

    func testBirthdayMenuKeepsItsAvatarAndPeerAction() throws {
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
        let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        let peer = TelegramUser(id: id, accessHash: nil, firstName: "Maya", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [.isVerified], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        var opened: PeerId?
        let menu = ChatListRowMenu.birthdays([peer], accountId: accountId) { opened = $0 }
        let record = try XCTUnwrap(menu.record.asList?.first)
        XCTAssertEqual(field(record, "title"), .string("Maya"))
        XCTAssertEqual(field(record, "image"), .string("peer:" + String(id.toInt64())))
        XCTAssertNil(field(record, "avatar"))
        let mark = try XCTUnwrap(field(record, "nameMark"))
        XCTAssertEqual(field(mark, "source"), .string("peerStatus:" + String(id.toInt64())))
        XCTAssertEqual(field(mark, "width"), .double(16))
        XCTAssertEqual(field(mark, "height"), .double(16))
        menu.perform(.int(-1))
        XCTAssertNil(opened)
        menu.perform(try XCTUnwrap(field(record, "id")))
        XCTAssertEqual(opened, id)
        let own = try XCTUnwrap(ChatListRowMenu.birthdays([peer], accountId: id) { _ in }.record.asList?.first)
        XCTAssertNil(field(own, "nameMark"))
    }
}
