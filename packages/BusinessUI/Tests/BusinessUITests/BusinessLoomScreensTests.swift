import Foundation
import XCTest
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import BusinessUI

final class BusinessLoomScreensTests: XCTestCase {
    func testBusinessLocationRequiresAnAccount() throws {
        let entry = try XCTUnwrap(LoomScreenRegistry.entry("business.location"))
        XCTAssertTrue(entry.header.requiresAccount)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        XCTAssertNil(LoomScreens.controller("business.location", environment: environment, account: nil))
    }

    func testQuickReplyShortcutLimitCountsCharactersNotBytes() {
        XCTAssertTrue(BusinessCustomChats.acceptsQuickReplyShortcut(String(repeating: "\u{3042}", count: 40)))
        XCTAssertFalse(BusinessCustomChats.acceptsQuickReplyShortcut(String(repeating: "a", count: 41)))
        XCTAssertFalse(BusinessCustomChats.acceptsQuickReplyShortcut(""))
    }

    func testSelectedMessagesExpandEachAlbumOnlyOnce() {
        struct Item { let id: Int; let group: Int? }
        let items = [Item(id: 1, group: 10), Item(id: 2, group: 10), Item(id: 3, group: 10), Item(id: 4, group: 20), Item(id: 5, group: 20), Item(id: 6, group: nil)]
        func select(_ ids: [Int], album: Bool = true) -> [Int] {
            customChatMessages(items, ids: ids, album: album, id: \.id, grouping: \.group).map(\.id)
        }
        XCTAssertEqual(select([2, 1, 4]), [1, 2, 4, 3, 5])
        XCTAssertEqual(select([2, 1, 4], album: false), [1, 2, 4])
        XCTAssertEqual(select([6, 99]), [6])
        XCTAssertEqual(select([]), [])
    }

    func testSendIntoAnExistingShortcutCompletes() {
        var results: [[EngineMessage.Id?]] = []
        var completed = false
        _ = Signal<[EngineMessage.Id?], NoError> { subscriber in
            AutomaticBusinessMessageSetupChatContents.deliverEnqueued([nil], to: subscriber, startsShortcut: false, track: { _ in XCTFail() })
            return EmptyDisposable
        }.start(next: { results.append($0) }, completed: { completed = true })
        XCTAssertEqual(results, [[nil]])
        XCTAssertTrue(completed)
    }
}
