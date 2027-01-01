import XCTest
import FoundationUtils; import Colors
import LocalAnimations
@testable import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramCore
@testable import ChatListUI

final class ChatListRowLoomMenuTests: ChatListTestCase {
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

    private func rows(_ items: [ContextMenuItem]) -> (menu: LoomAppMenu, entries: [LoomMenuEntry]) {
        let host = LoomMenuHost.menu(items), menu = LoomAppMenu(menu: host)
        return (menu, menu.entries(host))
    }

    func testRowMenuBecomesRecordsWithSubmenusHoversAndRichTitles() throws {
        var log: [String] = []
        let folders = ContextMenuItem("Add to Folder", itemImage: MenuAnimation.menu_add_to_folder.rawValue)
        let folderList = LoomMenuHost()
        folderList.items.append(folderItem { log.append($0) })
        folders.documentSubmenu = folderList
        let items = [ContextMenuItem("Pin", handler: { log.append("pick Pin") }, itemImage: MenuAnimation.menu_pin.rawValue), soundMenu { log.append($0) }, folders, ContextMenuItem.separator(), ContextMenuItem("Delete", handler: { log.append("pick Delete") }, destructive: true, itemImage: MenuAnimation.menu_delete.rawValue)]
        let (menu, entries) = rows(items), records = entries.map(\.data)
        XCTAssertEqual(records.count, 5)
        XCTAssertEqual(LoomAppMenuHooks.hasIcon(MenuAnimation.menu_pin.rawValue) ? field(records[0], "lottie") : .string(MenuAnimation.menu_pin.rawValue), .string(MenuAnimation.menu_pin.rawValue))
        XCTAssertTrue(entries[3].separator)
        XCTAssertEqual(field(records[4], "destructive"), .bool(true))

        let sounds = entries[1].submenu
        XCTAssertFalse(entries[1].picksWithSubmenu)
        XCTAssertEqual(sounds.map(\.hovers), [true, false, true])
        XCTAssertEqual(sounds.map { field($0.data, "checked") == .bool(true) }, [true, false, false])

        let folder = try XCTUnwrap(entries[2].submenu.first?.data)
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

        let note = try XCTUnwrap(field(sounds[2].data, "pick")?.asInt), silent = try XCTUnwrap(field(sounds[0].data, "pick")?.asInt)
        menu.items[note].hover?()
        menu.items[silent].hover?()
        XCTAssertNil(menu.items[try XCTUnwrap(field(records[0], "pick")?.asInt)].hover)
        XCTAssertEqual(log, ["hover Note", "hover Default"])
        menu.pick(note)
        XCTAssertEqual(log, ["hover Note", "hover Default", "pick Note"])
    }

    func testUnmuteWithSoundSubmenuStaysPickable() throws {
        var log: [String] = []
        let unmute = ContextMenuItem("Unmute", handler: { log.append("pick Unmute") }, itemImage: MenuAnimation.menu_unmuted.rawValue)
        let submenu = LoomMenuHost()
        submenu.items.append(soundMenu { log.append($0) })
        unmute.documentSubmenu = submenu
        let (menu, entries) = rows([unmute])
        XCTAssertTrue(entries[0].picksWithSubmenu)
        XCTAssertFalse(entries[0].hovers)
        XCTAssertFalse(try XCTUnwrap(entries[0].submenu.first).picksWithSubmenu)
        menu.pick(try XCTUnwrap(field(entries[0].data, "pick")?.asInt))
        XCTAssertEqual(log, ["pick Unmute"])
    }

    func testLocksKeysWidthsAndOwnImagesReachTheirRows() throws {
        let parent = ContextMenuItem("More"), sub = LoomMenuHost()
        sub.items.append(ContextMenuItem("Locked", locked: true))
        parent.documentSubmenu = sub
        let image = LoomImage(testPicture(), size: CGSize(width: 18, height: 18))
        let entries = rows([ContextMenuItem("Wide", removeTail: false), ContextMenuItem("Copy", keyEquivalent: .cmdc), ContextMenuItem("Info", removeTail: false, overrideWidth: 240), ContextMenuItem("Image", image: image), parent]).entries
        XCTAssertEqual(entries.map { field($0.data, "tail") }, [.bool(false), .bool(true), .bool(false), .bool(true), .bool(true)])
        XCTAssertEqual(entries[1].key, "⌘C")
        XCTAssertEqual(entries.map { field($0.data, "wrap") }, [nil, nil, .int(240), nil, nil])
        XCTAssertNotNil(field(entries[3].data, "image")?.asString)
        XCTAssertEqual(field(try XCTUnwrap(entries[4].submenu.first).data, "locked"), .bool(true))
    }

    func testBoldRunsCarryTheirWeight() throws {
        let item = ContextMenuItem("Bold plain", titleSpans: .list([.record(["text": "Bold", "weight": "semibold"]), .record(["text": " plain"])]))
        let record = try XCTUnwrap(rows([item]).entries.first?.data)
        let spans = try XCTUnwrap(field(record, "spans")?.asList)
        XCTAssertEqual(spans.map { field($0, "weight") }, [.string("semibold"), nil])
    }

    func testBirthdayMenuKeepsItsAvatarAndPeerAction() throws {
        let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
        let accountId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        let peer = TelegramUser(id: id, accessHash: nil, firstName: "Maya", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [.isVerified], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        var opened: EnginePeer.Id?
        let menu = ChatListRowMenu.birthdays([EnginePeer(peer)], accountId: accountId) { opened = $0 }
        let record = try XCTUnwrap(menu.record.asList?.first)
        XCTAssertEqual(field(record, "title"), .string("Maya"))
        XCTAssertEqual(field(record, "image"), .string("peer:" + String(id.toInt64())))
        XCTAssertNil(field(record, "avatar"))
        let mark = try XCTUnwrap(field(record, "nameMarks"))
        XCTAssertEqual(field(mark, "isVerified"), .bool(true))
        XCTAssertEqual(field(mark, "hasEmojiStatus"), .bool(false))
        menu.perform(.int(-1))
        XCTAssertNil(opened)
        menu.perform(try XCTUnwrap(field(record, "id")))
        XCTAssertEqual(opened, id)
        let own = try XCTUnwrap(ChatListRowMenu.birthdays([EnginePeer(peer)], accountId: id) { _ in }.record.asList?.first)
        XCTAssertNil(field(own, "nameMarks"))
    }
}
