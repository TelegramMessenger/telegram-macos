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
    override func tearDown() {
        AppActions.unregister(.businessOpenCustomChat)
        AppActions.unregister(.businessSelectChats)
        super.tearDown()
    }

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

    func testBusinessAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(ChatMode, ChatInitialAction?), Void>.businessOpenCustomChat.name, "business.openCustomChat")
        XCTAssertEqual(AppAction<BusinessSelectChatsRequest, Void>.businessSelectChats.name, "business.selectChats")
        AppActions.register(.businessOpenCustomChat) { _, _ in }
        AppActions.register(.businessSelectChats) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.businessOpenCustomChat))
        XCTAssertTrue(AppActions.isRegistered(.businessSelectChats))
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
