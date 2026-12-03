import XCTest
import TGUIKit
import LocalAnimations
import LoomCore
import InputDataUI
@testable import ChatListUI

final class MainTabMenuRecordsTests: XCTestCase {
    private let legacyBehaviors = [
        "Chats tab long hover with unread messages shows Read All with the folder-read animation; a pick runs its handler (confirmation, then mark all read)",
        "AI assistant tab long hover with unread chats shows Read All with the folder-read animation",
        "Fast settings shows Set Passcode without a passcode and Lock Telegram with one, both with the lock animation",
        "Fast settings shows Enable Dark Mode with the moon or Disable Dark Mode with the sun",
        "Fast settings shows Mute for 2 Hours with the mute animation or Unmute with the unmuted animation",
        "Account rows come first, then a separator, then the settings items",
        "Each item runs only its own handler when picked",
        "Account rows are a ContextMenuItem subclass: without the account-row record they are rejected by the bridge",
        "Without a mounted Loom tab bar screen MainTabBarMenus.show returns false",
    ]

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private final class AccountRow: ContextMenuItem {}

    private func bridge(accountRows: Bool) -> LoomContextMenuRecords {
        LoomContextMenuRecords(icon: ChatListRowLoomMenu.icon, spans: ChatListRowLoomMenu.spans, custom: { item in
            guard accountRows, item is AccountRow else { return nil }
            return ["title": .string(item.title), "image": .string("mainMenuAccount:1"), "badge": .string("3"), "badgeSpace": .bool(true)]
        })
    }

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }

    private func fastSettings(passcode: Bool, dark: Bool, unmuted: Bool, _ log: @escaping (String) -> Void) -> [ContextMenuItem] {
        [
            AccountRow("Second Account", handler: { log("switch account") }),
            ContextSeparatorItem(),
            passcode
                ? ContextMenuItem("Lock Telegram", handler: { log("lock") }, itemImage: MenuAnimation.menu_lock.value)
                : ContextMenuItem("Set Passcode", handler: { log("passcode") }, itemImage: MenuAnimation.menu_lock.value),
            ContextMenuItem(dark ? "Disable Dark Mode" : "Enable Dark Mode", handler: { log("dark") }, itemImage: dark ? MenuAnimation.menu_sun.value : MenuAnimation.menu_moon.value),
            ContextMenuItem(unmuted ? "Mute for 2 Hours" : "Unmute", handler: { log("mute") }, itemImage: unmuted ? MenuAnimation.menu_mute.value : MenuAnimation.menu_unmuted.value),
        ]
    }

    func testReadAllMenusConvertWithTheFolderReadIcon() throws {
        var log: [String] = []
        let bridge = bridge(accountRows: true)
        for (index, title) in ["Read All", "Read All Assistant"].enumerated() {
            let records = try XCTUnwrap(bridge.records([ContextMenuItem(title, handler: { log.append(title) }, itemImage: MenuAnimation.menu_folder_read.value)])?.asList, legacyBehaviors[index])
            XCTAssertNil(bridge.rejection, legacyBehaviors[index])
            XCTAssertEqual(records.count, 1, legacyBehaviors[index])
            XCTAssertEqual(field(records[0], "icon"), .string(MenuAnimation.menu_folder_read.rawValue), legacyBehaviors[index])
            XCTAssertEqual(field(records[0], "id"), .int(0), legacyBehaviors[index])
            bridge.pick(.int(0))
        }
        XCTAssertEqual(log, ["Read All", "Read All Assistant"], legacyBehaviors[0])
    }

    func testFastSettingsConvertInEveryState() throws {
        for passcode in [false, true] {
            for dark in [false, true] {
                for unmuted in [false, true] {
                    let bridge = bridge(accountRows: true)
                    let records = try XCTUnwrap(bridge.records(fastSettings(passcode: passcode, dark: dark, unmuted: unmuted, { _ in }))?.asList, bridge.rejection ?? "")
                    XCTAssertNil(bridge.rejection)
                    XCTAssertEqual(records.count, 5)
                    XCTAssertEqual(field(records[0], "title"), .string("Second Account"), legacyBehaviors[5])
                    XCTAssertEqual(field(records[0], "image"), .string("mainMenuAccount:1"), legacyBehaviors[5])
                    XCTAssertEqual(field(records[1], "separator"), .bool(true), legacyBehaviors[5])
                    XCTAssertEqual(field(records[2], "title"), .string(passcode ? "Lock Telegram" : "Set Passcode"), legacyBehaviors[2])
                    XCTAssertEqual(field(records[2], "icon"), .string(MenuAnimation.menu_lock.rawValue), legacyBehaviors[2])
                    XCTAssertEqual(field(records[3], "icon"), .string((dark ? MenuAnimation.menu_sun : MenuAnimation.menu_moon).rawValue), legacyBehaviors[3])
                    XCTAssertEqual(field(records[4], "icon"), .string((unmuted ? MenuAnimation.menu_mute : MenuAnimation.menu_unmuted).rawValue), legacyBehaviors[4])
                }
            }
        }
    }

    func testEachFastSettingsPickRunsOnlyItsHandler() throws {
        let expected = ["switch account", "lock", "dark", "mute"]
        for (pick, name) in expected.enumerated() {
            var log: [String] = []
            let bridge = bridge(accountRows: true)
            let records = try XCTUnwrap(bridge.records(fastSettings(passcode: true, dark: false, unmuted: true, { log.append($0) }))?.asList)
            let ids = records.compactMap { field($0, "id") }
            XCTAssertEqual(ids, [.int(0), .int(1), .int(2), .int(3)], legacyBehaviors[6])
            bridge.pick(ids[pick])
            XCTAssertEqual(log, [name], legacyBehaviors[6])
        }
    }

    func testAccountRowsWithoutTheirRecordAreRejected() {
        let bridge = bridge(accountRows: false)
        XCTAssertNil(bridge.records(fastSettings(passcode: false, dark: false, unmuted: false, { _ in })), legacyBehaviors[7])
        XCTAssertNotNil(bridge.rejection, legacyBehaviors[7])
    }

    func testWithoutTheTabBarScreenShowReturnsFalse() throws {
        let menu = ContextMenu(betterInside: true)
        menu.addItem(ContextMenuItem("Read All", handler: {}, itemImage: MenuAnimation.menu_folder_read.value))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        XCTAssertFalse(MainTabBarMenus().show(menu, event: event, anchor: NSView(frame: .zero)), legacyBehaviors[8])
    }
}
