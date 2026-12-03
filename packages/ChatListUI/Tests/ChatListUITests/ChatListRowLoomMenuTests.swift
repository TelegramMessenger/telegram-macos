import XCTest
import TGUIKit
import LocalAnimations
import InlineStickerLayer
import InputView
import LoomCore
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
        let sound = ContextMenuItem("Sound", handler: {}, itemImage: MenuAnimation.menu_music.value)
        let list = ContextMenu()
        list.addItem(ContextMenuItem("Default", handler: { log("pick Default") }, hover: { log("hover Default") }, state: .on))
        list.addItem(ContextSeparatorItem())
        list.addItem(ContextMenuItem("Note", handler: { log("pick Note") }, hover: { log("hover Note") }))
        sound.submenu = list
        return sound
    }

    private func folderItem(_ log: @escaping (String) -> Void) -> ContextMenuItem {
        let attr = NSMutableAttributedString(string: "🎉 Party", attributes: [.foregroundColor: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), .font: NSFont.systemFont(ofSize: 13)])
        attr.addAttribute(TextInputAttributes.embedded, value: InlineStickerItem(source: .attribute(TextInputTextCustomEmojiAttribute(fileId: 42, file: nil, emoji: "🎉")), playPolicy: .framesCount(1)), range: NSRange(location: 0, length: 2))
        let item = ContextMenuItem("🎉 Party", handler: { log("pick Party") }, state: .on, itemImage: MenuAnimation.menu_add_to_folder.value, attributedTitle: attr, customTextView: { nil })
        item.isEnabled = false
        return item
    }

    func testRowMenuBecomesRecordsWithSubmenusHoversAndRichTitles() throws {
        var log: [String] = []
        let folders = ContextMenuItem("Add to Folder", itemImage: MenuAnimation.menu_add_to_folder.value)
        let folderList = ContextMenu()
        folderList.addItem(folderItem { log.append($0) })
        folders.submenu = folderList
        let items = [ContextMenuItem("Pin", handler: { log.append("pick Pin") }, itemImage: MenuAnimation.menu_pin.value), soundMenu { log.append($0) }, folders, ContextSeparatorItem(), ContextMenuItem("Delete", handler: { log.append("pick Delete") }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value)]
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

    func testUnsupportedMenuRecordsAreRejected() {
        let menu = ChatListRowLoomMenu()
        XCTAssertNil(menu.records([ContextMenuItem("Locked", locked: true)]))
        XCTAssertNil(menu.records([ContextMenuItem("Wide", removeTail: false)]))
        let keyed = menu.records([ContextMenuItem("Copy", keyEquivalent: .cmdc), ContextMenuItem("Info", removeTail: false, overrideWidth: 240)])?.asList
        XCTAssertEqual(keyed.map { $0.map { field($0, "key") } }, [.string("⌘C"), nil])
        XCTAssertEqual(keyed.map { $0.map { field($0, "wrap") } }, [nil, .int(240)])
        XCTAssertNil(menu.records([ContextMenuItem("Image", image: NSImage(size: NSSize(width: 18, height: 18)))]))
        let parent = ContextMenuItem("More")
        let sub = ContextMenu()
        sub.addItem(ContextMenuItem("Locked", locked: true))
        parent.submenu = sub
        XCTAssertNil(menu.records([ContextMenuItem("Fine"), parent]))
        XCTAssertNotNil(menu.records([ContextMenuItem("Fine")]))
        XCTAssertNil(menu.rejection)
        XCTAssertNil(menu.records([ContextMenuItem("Fine"), parent]))
        XCTAssertEqual(menu.rejection, "Locked: locked")
    }

    func testBoldRunsCarryTheirWeight() throws {
        let attr = NSMutableAttributedString(string: "Bold", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)])
        attr.append(NSAttributedString(string: " plain", attributes: [.font: NSFont.systemFont(ofSize: 13)]))
        let spans = try XCTUnwrap(ChatListRowLoomMenu.spans(attr).asList)
        XCTAssertEqual(spans.map { field($0, "weight") }, [.string("semibold"), nil])
    }

    func testBirthdayMenuKeepsItsAvatarAndPeerAction() throws {
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
        let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        let peer = TelegramUser(id: id, accessHash: nil, firstName: "Maya", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [.isVerified], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        var opened = false
        let menu = ChatListRowLoomMenu()
        let record = try XCTUnwrap(menu.records([ChatListBirthdayMenuItem(peer: peer, accountPeerId: accountId) { opened = true }])?.asList?.first)
        XCTAssertEqual(field(record, "title"), .string("Maya"))
        XCTAssertEqual(field(record, "image"), .string("peer:" + String(id.toInt64())))
        XCTAssertNil(field(record, "avatar"))
        let mark = try XCTUnwrap(field(record, "nameMark"))
        XCTAssertEqual(field(mark, "source"), .string("peerStatus:" + String(id.toInt64())))
        XCTAssertEqual(field(mark, "width"), .double(16))
        XCTAssertEqual(field(mark, "height"), .double(16))
        menu.pick(try XCTUnwrap(field(record, "id")))
        XCTAssertTrue(opened)

        let own = try XCTUnwrap(menu.records([ChatListBirthdayMenuItem(peer: peer, accountPeerId: id) {}])?.asList?.first)
        XCTAssertNil(field(own, "nameMark"))
    }

    func testFolderMenuItemsKeepTheirRecordsInTheRowMenu() throws {
        func make(_ folder: Bool, _ title: String, checked: Bool, enabled: Bool) -> ContextMenuItem {
            let attr = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), .font: NSFont.systemFont(ofSize: 13)])
            let item = folder
                ? ChatListFolderMenuItem(title, handler: {}, state: checked ? .on : nil, itemImage: MenuAnimation.menu_add_to_folder.value, attributedTitle: attr)
                : ContextMenuItem(title, handler: {}, state: checked ? .on : nil, itemImage: MenuAnimation.menu_add_to_folder.value, attributedTitle: attr)
            item.isEnabled = enabled
            return item
        }
        func folders(_ folder: Bool) -> [ContextMenuItem] {
            let parent = ContextMenuItem("Add to Folder", itemImage: MenuAnimation.menu_add_to_folder.value)
            let list = ContextMenu()
            list.addItem(make(folder, "Work", checked: true, enabled: true))
            list.addItem(make(folder, "Personal", checked: false, enabled: false))
            parent.submenu = list
            return [ContextMenuItem("Pin", handler: {}, itemImage: MenuAnimation.menu_pin.value), parent]
        }
        let plain = try XCTUnwrap(ChatListRowLoomMenu().records(folders(false)))
        let marked = try XCTUnwrap(ChatListRowLoomMenu().records(folders(true)))
        XCTAssertEqual(marked, plain)
        XCTAssertEqual(make(true, "Work", checked: false, enabled: true).rowFields["spansTop"] as? Int, 0)
    }
}
