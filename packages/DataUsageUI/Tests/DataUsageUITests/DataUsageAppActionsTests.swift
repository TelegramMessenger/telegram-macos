import XCTest
import ChatModeTypes
import InputDataUI
import Postbox
import SwiftSignalKit
import Foundation; import LoomCore; import LoomUI; import PlatformServices; import Colors
import TelegramContext
import TelegramCore
@testable import DataUsageUI

final class DataUsageAppActionsTests: XCTestCase {
    private func check<Input, Output>(_ action: AppAction<Input, Output>, _ name: String, handler: @escaping (any AccountContextProtocol, Input) -> Output) {
        XCTAssertEqual(action.name, name)
        AppActions.register(action, handler)
        defer { AppActions.unregister(action) }
        XCTAssertTrue(AppActions.isRegistered(action), name)
    }

    func testDataUsageScreensAndAppActionsRegister() {
        XCTAssertNotNil(LoomScreenRegistry.entry("storage.usage"))
        check(AppAction<(TelegramMediaFile, ChatHistoryEntryId, InteractionContentViewProtocol?), Void>.dataUsageShowQuickLookPreview, "dataUsage.showQuickLookPreview") { _, _ in }
        check(AppAction<(PeerId, Bool, Int64), Void>.dataUsageOpenForum, "dataUsage.openForum") { _, _ in }
        check(AppAction<MessageId, Void>.dataUsageOpenMessage, "dataUsage.openMessage") { _, _ in }
        check(AppAction<(Message, InteractionContentViewProtocol?), Void>.dataUsageShowChatGallery, "dataUsage.showChatGallery") { _, _ in }
        check(AppAction<PeerId?, Void>.dataUsageClearWidgetStorage, "dataUsage.clearWidgetStorage") { _, _ in }
    }
}
