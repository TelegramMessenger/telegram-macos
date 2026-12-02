import Cocoa
import XCTest
import AppAnalytics
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import FolderSharingUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils
@testable import ChatListUI

final class ChatListAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.chatListPushPeerInfo)
        AppActions.unregister(.chatListMakeFilterController)
        AppActions.unregister(.chatListMakeFiltersListController)
        AppActions.unregister(.chatListFilterContextMenuItems)
        AppActions.unregister(.chatListComposeCreateGroup)
        AppActions.unregister(.chatListComposeCreateSecretChat)
        AppActions.unregister(.chatListComposeCreateChannel)
        AppActions.unregister(.chatListOpenPrivacySettings)
        AppActions.unregister(.chatListUpdateGlobalPeer)
        AppActions.unregister(.chatListCollapseOrExpandArchive)
        AppActions.unregister(.chatListToggleHideArchive)
        AppActions.unregister(.chatListNavigateToChat)
        AppActions.unregister(.chatListMakeChatController)
        AppActions.unregister(.chatListMakeChatControllerWithMode)
        AppActions.unregister(.chatListMakeChatAdditionController)
        AppActions.unregister(.chatListMakeChatAdditionControllerWithFocus)
        AppActions.unregister(.chatListMakeChatAdditionControllerWithMode)
        AppActions.unregister(.chatListMakeSharedFolderClosureController)
        AppActions.unregister(.chatListSetAnimateGroupNextTransition)
        AppActions.unregister(.chatListHidePromoItem)
        AppActions.unregister(.chatListOpenPeerInNewWindow)
        AppActions.unregister(.chatListInApp)
        AppActions.unregister(.chatListMakeForwardMessagesModal)
        AppActions.unregister(.chatListMakeTabBadgeNode)
        AppActions.unregister(.chatListMakeTabAllBadgeNode)
        AppActions.unregister(.chatListMakeSearchAdAboutController)
        AppActions.unregister(.chatListNavigateToChatWithCallback)
        AppActions.unregister(.chatListAIAssistant)
        AppActions.unregister(.chatListOpenAIAssistant)
        AppActions.unregister(.chatListAIAssistantMenuItems)
        AppActions.unregister(.chatListAIChats)
        AppActions.unregister(.chatListOpenAIChat)
        AppActions.unregister(.chatListHideAIChat)
        AppActions.unregister(.chatListPinAIChat)
        AppActions.unregister(.chatListMarkAIChatRead)
        AppActions.unregister(.chatListOpenAIChatProfile)
        AppActions.unregister(.chatListOpenedAIChat)
        AppActions.unregister(.chatListMainEffectiveNavigation)
        AppActions.unregister(.chatListMakeChatListController)
        AppActions.unregister(.chatListMakeCreateForumTopicController)
        AppActions.unregister(.chatListMakeEditForumTopicController)
        AppActions.unregister(.chatListFormatPhoneNumber)
        AppActions.unregister(.chatListCrashReportCard)
        AppActions.unregister(.chatListOpenDemoAccount)
        super.tearDown()
    }

    func testChatListAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(NavigationViewController, PeerId), Void>.chatListPushPeerInfo.name, "chatList.pushPeerInfo")
        XCTAssertEqual(AppAction<ChatListFilter, ViewController?>.chatListMakeFilterController.name, "chatList.makeFilterController")
        XCTAssertEqual(AppAction<Void, ViewController>.chatListMakeFiltersListController.name, "chatList.makeFiltersListController")
        XCTAssertEqual(AppAction<(ChatListFilter, Int?, Bool?), [ContextMenuItem]>.chatListFilterContextMenuItems.name, "chatList.filterContextMenuItems")
        XCTAssertEqual(AppAction<Void, Void>.chatListComposeCreateGroup.name, "chatList.composeCreateGroup")
        XCTAssertEqual(AppAction<Void, Void>.chatListComposeCreateSecretChat.name, "chatList.composeCreateSecretChat")
        XCTAssertEqual(AppAction<Void, Void>.chatListComposeCreateChannel.name, "chatList.composeCreateChannel")
        XCTAssertEqual(AppAction<Void, Void>.chatListOpenPrivacySettings.name, "chatList.openPrivacySettings")
        XCTAssertEqual(AppAction<Void, Void>.chatListUpdateGlobalPeer.name, "chatList.updateGlobalPeer")
        XCTAssertEqual(AppAction<Void, Void>.chatListCollapseOrExpandArchive.name, "chatList.collapseOrExpandArchive")
        XCTAssertEqual(AppAction<Void, Void>.chatListToggleHideArchive.name, "chatList.toggleHideArchive")
        XCTAssertEqual(AppAction<(NavigationViewController?, ChatLocation, ChatFocusTarget?, ChatInitialAction?, Bool, Bool, ViewControllerStyle?, Bool), Void>.chatListNavigateToChat.name, "chatList.navigateToChat")
        XCTAssertEqual(AppAction<(ChatLocation, ChatInitialAction?), ViewController>.chatListMakeChatController.name, "chatList.makeChatController")
        XCTAssertEqual(AppAction<(ChatLocation, ChatMode, Atomic<ChatLocationContextHolder?>?), ViewController>.chatListMakeChatControllerWithMode.name, "chatList.makeChatControllerWithMode")
        XCTAssertEqual(AppAction<ChatLocation, ViewController>.chatListMakeChatAdditionController.name, "chatList.makeChatAdditionController")
        XCTAssertEqual(AppAction<(ChatLocation, ChatFocusTarget?, ChatInitialAction?), ViewController>.chatListMakeChatAdditionControllerWithFocus.name, "chatList.makeChatAdditionControllerWithFocus")
        XCTAssertEqual(AppAction<(ChatLocation, ChatMode), ViewController>.chatListMakeChatAdditionControllerWithMode.name, "chatList.makeChatAdditionControllerWithMode")
        XCTAssertEqual(AppAction<JoinCloudFolderMode, ModalViewController?>.chatListMakeSharedFolderClosureController.name, "chatList.makeSharedFolderClosureController")
        XCTAssertEqual(AppAction<EngineChatList.Group, Void>.chatListSetAnimateGroupNextTransition.name, "chatList.setAnimateGroupNextTransition")
        XCTAssertEqual(AppAction<PeerId, Void>.chatListHidePromoItem.name, "chatList.hidePromoItem")
        XCTAssertEqual(AppAction<PeerId, Void>.chatListOpenPeerInNewWindow.name, "chatList.openPeerInNewWindow")
        XCTAssertEqual(AppAction<(String, PeerId?, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), ChatListInAppLink>.chatListInApp.name, "chatList.inApp")
        XCTAssertEqual(AppAction<[Message], ModalViewController?>.chatListMakeForwardMessagesModal.name, "chatList.makeForwardMessagesModal")
        XCTAssertEqual(AppAction<Void, Node>.chatListMakeTabBadgeNode.name, "chatList.makeTabBadgeNode")
        XCTAssertEqual(AppAction<Void, Node>.chatListMakeTabAllBadgeNode.name, "chatList.makeTabAllBadgeNode")
        XCTAssertEqual(AppAction<Void, ModalViewController?>.chatListMakeSearchAdAboutController.name, "chatList.makeSearchAdAboutController")
        XCTAssertEqual(AppAction<(NavigationViewController?, ChatLocation, ChatMode, ChatFocusTarget?, ChatInitialAction?, Atomic<ChatLocationContextHolder?>?, Bool, ViewControllerStyle?, AnalyticsContext?, (ViewController) -> Void), Void>.chatListNavigateToChatWithCallback.name, "chatList.navigateToChatWithCallback")
        XCTAssertEqual(AppAction<Void, Signal<ChatListAIAssistantItem?, NoError>>.chatListAIAssistant.name, "chatList.aiAssistant")
        XCTAssertEqual(AppAction<Bool, Void>.chatListOpenAIAssistant.name, "chatList.openAIAssistant")
        XCTAssertEqual(AppAction<Void, [ContextMenuItem]>.chatListAIAssistantMenuItems.name, "chatList.aiAssistantMenuItems")
        XCTAssertEqual(AppAction<Void, Signal<[ChatListAIChatItem], NoError>>.chatListAIChats.name, "chatList.aiChats")
        XCTAssertEqual(AppAction<(Int32, Bool), Void>.chatListOpenAIChat.name, "chatList.openAIChat")
        XCTAssertEqual(AppAction<Int32, Void>.chatListHideAIChat.name, "chatList.hideAIChat")
        XCTAssertEqual(AppAction<(Int32, Bool), Void>.chatListPinAIChat.name, "chatList.pinAIChat")
        XCTAssertEqual(AppAction<Int32, Void>.chatListMarkAIChatRead.name, "chatList.markAIChatRead")
        XCTAssertEqual(AppAction<Int32, Void>.chatListOpenAIChatProfile.name, "chatList.openAIChatProfile")
        XCTAssertEqual(AppAction<PeerId, Int32?>.chatListOpenedAIChat.name, "chatList.openedAIChat")
        XCTAssertEqual(AppAction<Void, NavigationViewController>.chatListMainEffectiveNavigation.name, "chatList.mainEffectiveNavigation")
        XCTAssertEqual(AppAction<(Bool, PeerListMode), ViewController>.chatListMakeChatListController.name, "chatList.makeChatListController")
        XCTAssertEqual(AppAction<PeerId, ViewController>.chatListMakeCreateForumTopicController.name, "chatList.makeCreateForumTopicController")
        XCTAssertEqual(AppAction<(PeerId, MessageHistoryThreadData, Int64), ViewController>.chatListMakeEditForumTopicController.name, "chatList.makeEditForumTopicController")
        XCTAssertEqual(AppAction<String, String>.chatListFormatPhoneNumber.name, "chatList.formatPhoneNumber")
        XCTAssertEqual(AppAction<Void, Signal<ChatListCrashReportCard?, NoError>>.chatListCrashReportCard.name, "chatList.crashReportCard")
        XCTAssertEqual(AppAction<AccountRecordId, Void>.chatListOpenDemoAccount.name, "chatList.openDemoAccount")
        AppActions.register(.chatListPushPeerInfo) { _, _ in }
        AppActions.register(.chatListOpenPrivacySettings) { _, _ in }
        AppActions.register(.chatListAIChats) { _, _ in .single([]) }
        AppActions.register(.chatListFormatPhoneNumber) { _, number in number }
        XCTAssertTrue(AppActions.isRegistered(.chatListPushPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.chatListOpenPrivacySettings))
        XCTAssertTrue(AppActions.isRegistered(.chatListAIChats))
        XCTAssertTrue(AppActions.isRegistered(.chatListFormatPhoneNumber))
    }
}
