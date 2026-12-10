import XCTest
import ChatHistoryModel
import ChatModeTypes
import Cocoa
import FeatureNavigation
import InputDataUI
import InputTextView
import InputView
import LoomCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils
@testable import ChatUI

final class ChatLoomScreensTests: XCTestCase {
    private let screenIds = [
        "chat.declinesuggestpost",
        "chat.edit_post_suggestion",
        "chat.fact_check",
        "chat.newcontact",
        "chat.rich_editor.code_language",
        "chat.vcard",
        "chat.delete_group_messages",
        "chat.dice.stake",
        "chat.rich_editor.formula",
        "input.swap.suggestions",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.chatExecuteInAppLink)
        AppActions.unregister(.chatShowStories)
        AppActions.unregister(.chatNavigateToChatWithFocus)
        AppActions.unregister(.chatRemoveThreadInteractively)
        AppActions.unregister(.chatCloseDeletedSavedChat)
        AppActions.unregister(.chatConfirmDiscardRecording)
        AppActions.unregister(.chatHandleReselect)
        AppActions.unregister(.chatFocusHashtagSearchMessage)
        AppActions.unregister(.chatShowHashtagSearchMessages)
        AppActions.unregister(.chatMakeScrollUpButton)
        AppActions.unregister(.chatIsInlineResultAction)
        AppActions.unregister(.chatFocusMessage)
        AppActions.unregister(.chatFocusOrInvokeTopic)
        AppActions.unregister(.chatResolveUsername)
        AppActions.unregister(.chatListTakeInteractiveStatus)
        AppActions.unregister(.chatListSetReactionStatus)
        AppActions.unregister(.chatListMakeCustomReactionEffectView)
        AppActions.unregister(.inputTextViewContextQueryRange)
        AppActions.unregister(.featureConfirmLockdownChatExtendedSignal)
        AppActions.unregister(.featureChatListMessagePreview)
        AppActions.unregister(.chatMakeControllerWithReady)
        AppActions.unregister(.chatPushAdditionController)
        AppActions.unregister(.chatMakeEventLogInteraction)
        AppActions.unregister(.chatMakeCompactEventLogServiceItem)
        AppActions.unregister(.chatMakeEventLogRows)
        AppActions.unregister(.chatIsEventLogHistoryEnabled)
        AppActions.unregister(.chatMakeEventLogHistory)
        ChatHTMLDemoHooks.install(ChatHTMLDemoHooks())
        LoomAppMenuHooks.menuAnimationIcon = { _ in nil }
        super.tearDown()
    }

    func testRegisterPopulatesChatScreensWithBundledDocuments() throws {
        ChatHTMLDemoHooks.install(ChatHTMLDemoHooks())
        LoomAppMenuHooks.menuAnimationIcon = { _ in nil }
        XCTAssertNil(ChatHTMLDemoHooks.shared.makeCache())
        XCTAssertNil(LoomAppMenuHooks.menuAnimationIcon("menu_delete"))
        ChatLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
        XCTAssertEqual(AppAction<(NSString, (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void), Void>.chatExecuteInAppLink.name, "chat.executeInAppLink")
        XCTAssertEqual(AppAction<(Bool, StoryInitialIndex?, Bool), Void>.chatShowStories.name, "chat.showStories")
        XCTAssertEqual(AppAction<(NavigationViewController?, ChatLocation, ChatFocusTarget?, ChatInitialAction?), Void>.chatNavigateToChatWithFocus.name, "chat.navigateToChatWithFocus")
        XCTAssertEqual(AppAction<(PeerId, Int64?, PeerId?), Signal<Bool, NoError>>.chatRemoveThreadInteractively.name, "chat.removeThreadInteractively")
        XCTAssertEqual(AppAction<Int64, Void>.chatCloseDeletedSavedChat.name, "chat.closeDeletedSavedChat")
        XCTAssertEqual(AppAction<(ViewController, () -> Void), Bool>.chatConfirmDiscardRecording.name, "chat.confirmDiscardRecording")
        XCTAssertEqual(AppAction<(NavigationViewController, Bool), Bool>.chatHandleReselect.name, "chat.handleReselect")
        XCTAssertEqual(AppAction<(ViewController?, String, Bool, Message), Bool>.chatFocusHashtagSearchMessage.name, "chat.focusHashtagSearchMessage")
        XCTAssertEqual(AppAction<(NavigationViewController, String, Bool, (SearchMessagesResult, SearchMessagesState)?), Void>.chatShowHashtagSearchMessages.name, "chat.showHashtagSearchMessages")
        XCTAssertEqual(AppAction<LoomUIEnvironment?, ImageButton>.chatMakeScrollUpButton.name, "chat.makeScrollUpButton")
        XCTAssertEqual(AppAction<NavigationModalAction, Bool>.chatIsInlineResultAction.name, "chat.isInlineResultAction")
        XCTAssertEqual(AppAction<(ViewController?, PeerId, ChatFocusTarget, Bool, Bool), Bool>.chatFocusMessage.name, "chat.focusMessage")
        XCTAssertEqual(AppAction<(ViewController?, PeerId, Int64, Bool, MessageId?, ChatInitialAction?, (() -> Void)?), Bool>.chatFocusOrInvokeTopic.name, "chat.focusOrInvokeTopic")
        XCTAssertEqual(AppAction<String, Signal<Peer?, NoError>>.chatResolveUsername.name, "chat.resolveUsername")
        XCTAssertEqual(AppAction<Void, (fileId: Int64?, rect: NSRect?)?>.chatListTakeInteractiveStatus.name, "chatList.takeInteractiveStatus")
        XCTAssertEqual(AppAction<(TelegramMediaFile, TelegramUser, Int32, Int32?, NSRect?, StarGift.UniqueGift?), Void>.chatListSetReactionStatus.name, "chatList.setReactionStatus")
        XCTAssertEqual(AppAction<(NSRect, Int64, () -> Void), View>.chatListMakeCustomReactionEffectView.name, "chatList.makeCustomReactionEffectView")
        XCTAssertEqual(AppAction<(ChatTextInputState, Bool), Range<String.Index>?>.inputTextViewContextQueryRange.name, "inputTextView.contextQueryRange")
        XCTAssertEqual(AppAction<PeerId, Signal<Bool, NoError>>.featureConfirmLockdownChatExtendedSignal.name, "feature.confirmLockdownChatExtendedSignal")
        XCTAssertEqual(AppAction<Message, NSAttributedString>.featureChatListMessagePreview.name, "feature.chatListMessagePreview")
        XCTAssertEqual(AppAction<PeerId, (ViewController, Signal<Bool, NoError>)>.chatMakeControllerWithReady.name, "chat.makeControllerWithReady")
        XCTAssertEqual(AppAction<(NavigationViewController, PeerId, ChatFocusTarget), Void>.chatPushAdditionController.name, "chat.pushAdditionController")
        XCTAssertEqual(AppAction<(PeerId, Peer), ChatEventLogInteractionHandle>.chatMakeEventLogInteraction.name, "chat.makeEventLogInteraction")
        XCTAssertEqual(AppAction<ChatEventLogCompactServiceInput, AnyObject?>.chatMakeCompactEventLogServiceItem.name, "chat.makeCompactEventLogServiceItem")
        XCTAssertEqual(AppAction<ChatEventLogInteractionHandle, ChatEventLogRowsHandle?>.chatMakeEventLogRows.name, "chat.makeEventLogRows")
        XCTAssertEqual(AppAction<ChatEventLogInteractionHandle, Bool>.chatIsEventLogHistoryEnabled.name, "chat.isEventLogHistoryEnabled")
        XCTAssertEqual(AppAction<ChatEventLogHistoryRequest, ChatEventLogHistoryHandle?>.chatMakeEventLogHistory.name, "chat.makeEventLogHistory")
        XCTAssertTrue(AppActions.isRegistered(.chatExecuteInAppLink))
        XCTAssertTrue(AppActions.isRegistered(.chatShowStories))
        XCTAssertTrue(AppActions.isRegistered(.chatNavigateToChatWithFocus))
        XCTAssertTrue(AppActions.isRegistered(.chatRemoveThreadInteractively))
        XCTAssertTrue(AppActions.isRegistered(.chatCloseDeletedSavedChat))
        XCTAssertTrue(AppActions.isRegistered(.chatConfirmDiscardRecording))
        XCTAssertTrue(AppActions.isRegistered(.chatHandleReselect))
        XCTAssertTrue(AppActions.isRegistered(.chatFocusHashtagSearchMessage))
        XCTAssertTrue(AppActions.isRegistered(.chatShowHashtagSearchMessages))
        XCTAssertTrue(AppActions.isRegistered(.chatMakeScrollUpButton))
        XCTAssertTrue(AppActions.isRegistered(.chatIsInlineResultAction))
        XCTAssertTrue(AppActions.isRegistered(.chatFocusMessage))
        XCTAssertTrue(AppActions.isRegistered(.chatFocusOrInvokeTopic))
        XCTAssertTrue(AppActions.isRegistered(.chatResolveUsername))
        XCTAssertTrue(AppActions.isRegistered(.chatListTakeInteractiveStatus))
        XCTAssertTrue(AppActions.isRegistered(.chatListSetReactionStatus))
        XCTAssertTrue(AppActions.isRegistered(.chatListMakeCustomReactionEffectView))
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewContextQueryRange))
        XCTAssertTrue(AppActions.isRegistered(.featureConfirmLockdownChatExtendedSignal))
        XCTAssertTrue(AppActions.isRegistered(.featureChatListMessagePreview))
        XCTAssertTrue(AppActions.isRegistered(.chatMakeControllerWithReady))
        XCTAssertTrue(AppActions.isRegistered(.chatPushAdditionController))
        XCTAssertTrue(AppActions.isRegistered(.chatMakeEventLogInteraction))
        XCTAssertTrue(AppActions.isRegistered(.chatMakeCompactEventLogServiceItem))
        XCTAssertTrue(AppActions.isRegistered(.chatMakeEventLogRows))
        XCTAssertTrue(AppActions.isRegistered(.chatIsEventLogHistoryEnabled))
        XCTAssertTrue(AppActions.isRegistered(.chatMakeEventLogHistory))
        XCTAssertNotNil(ChatHTMLDemoHooks.shared.makeCache())
        XCTAssertNotNil(LoomAppMenuHooks.menuAnimationIcon("menu_delete"))
        XCTAssertNil(LoomAppMenuHooks.menuAnimationIcon("nonexistent_menu_animation"))
    }
}
