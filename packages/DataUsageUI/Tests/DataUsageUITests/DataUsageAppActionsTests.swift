import XCTest
import ChatModeTypes
import InputDataUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
@testable import DataUsageUI

final class DataUsageAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.dataUsageMakeAddExceptionModal)
        AppActions.unregister(.dataUsageShowQuickLookPreview)
        AppActions.unregister(.dataUsageOpenForum)
        AppActions.unregister(.dataUsageMakeChatAdditionController)
        AppActions.unregister(.dataUsageShowChatGallery)
        AppActions.unregister(.dataUsageClearWidgetStorage)
        super.tearDown()
    }

    func testDataUsageScreensAndAppActionsRegister() {
        DataUsageLoomScreens.register()
        XCTAssertNotNil(LoomScreenRegistry.entry("storage.usage"))
        XCTAssertEqual(AppAction<(CacheStorageSettings.PeerStorageCategory, [StorageCacheException], ([PeerId]) -> Signal<Never, NoError>), ModalViewController?>.dataUsageMakeAddExceptionModal.name, "dataUsage.makeAddExceptionModal")
        XCTAssertEqual(AppAction<(TelegramMediaFile, ChatHistoryEntryId, InteractionContentViewProtocol?), Void>.dataUsageShowQuickLookPreview.name, "dataUsage.showQuickLookPreview")
        XCTAssertEqual(AppAction<(PeerId, Bool, Int64), Void>.dataUsageOpenForum.name, "dataUsage.openForum")
        XCTAssertEqual(AppAction<(ChatLocation, MessageId), ViewController>.dataUsageMakeChatAdditionController.name, "dataUsage.makeChatAdditionController")
        XCTAssertEqual(AppAction<(Message, InteractionContentViewProtocol?), Void>.dataUsageShowChatGallery.name, "dataUsage.showChatGallery")
        XCTAssertEqual(AppAction<PeerId?, Void>.dataUsageClearWidgetStorage.name, "dataUsage.clearWidgetStorage")
        AppActions.register(.dataUsageMakeAddExceptionModal) { _, _ in nil }
        AppActions.register(.dataUsageShowQuickLookPreview) { _, _ in }
        AppActions.register(.dataUsageOpenForum) { _, _ in }
        AppActions.register(.dataUsageMakeChatAdditionController) { _, _ in ViewController() }
        AppActions.register(.dataUsageShowChatGallery) { _, _ in }
        AppActions.register(.dataUsageClearWidgetStorage) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.dataUsageMakeAddExceptionModal))
        XCTAssertTrue(AppActions.isRegistered(.dataUsageShowQuickLookPreview))
        XCTAssertTrue(AppActions.isRegistered(.dataUsageOpenForum))
        XCTAssertTrue(AppActions.isRegistered(.dataUsageMakeChatAdditionController))
        XCTAssertTrue(AppActions.isRegistered(.dataUsageShowChatGallery))
        XCTAssertTrue(AppActions.isRegistered(.dataUsageClearWidgetStorage))
    }
}
