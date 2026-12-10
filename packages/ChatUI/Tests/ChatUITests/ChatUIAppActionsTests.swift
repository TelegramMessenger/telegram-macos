import Cocoa
import XCTest
import AppAnalytics
import ChatHistoryModel
import ChatModeTypes
import InputView
import Postbox
import RichTextEditorCore
import SwiftSignalKit
import TGUIKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramUtils
@testable import ChatUI

final class ChatUIAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.chatPanelsMeUrlHost)
        AppActions.unregister(.chatAgentPairedInlineBot)
        AppActions.unregister(.chatInterfaceFreezeAlert)
        AppActions.unregister(.chatInterfaceResolveUsername)
        AppActions.unregister(.chatInterfaceMakeGroupCallPanelData)
        AppActions.unregister(.chatInterfaceSetTempState)
        AppActions.unregister(.chatInterfaceInputSource)
        AppActions.unregister(.chatInterfaceShareSwitchInlineQuery)
        AppActions.unregister(.chatInterfaceShowLoginWidgetConfirmation)
        AppActions.unregister(.chatInterfaceUrlPreviewInAppLink)
        AppActions.unregister(.chatInterfaceNewsFeedEnabled)
        if #available(macOS 10.15, *) {
            AppActions.unregister(.chatInputWalletContext)
            AppActions.unregister(.chatInputMakeWalletSendController)
            AppActions.unregister(.chatInputMakeWalletSendControllerWithContext)
        }
        AppActions.unregister(.chatInputMakeSuggestPostPanelModel)
        AppActions.unregister(.chatInputMakeUrlPreviewModel)
        AppActions.unregister(.chatInputMakeEditMessageModel)
        AppActions.unregister(.chatInputMakeForwardPanelModel)
        AppActions.unregister(.chatInputMakeForwardMessagesModal)
        AppActions.unregister(.chatInputMakeTranslateModal)
        AppActions.unregister(.chatInputMakeTranslateModalWithContext)
        AppActions.unregister(.chatInputMakeRichTranslateModal)
        AppActions.unregister(.chatInputMakeRichTranslateModalWithContext)
        AppActions.unregister(.chatInputMakeStickerPackPreview)
        AppActions.unregister(.chatInputMakeEmojiPicker)
        AppActions.unregister(.chatInputMakeEmojiPickerWithContext)
        super.tearDown()
    }

    func testChatUIAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, String>.chatPanelsMeUrlHost.name, "chatPanels.meUrlHost")
        XCTAssertEqual(AppAction<Void, Signal<Peer?, NoError>>.chatAgentPairedInlineBot.name, "chatAgent.pairedInlineBot")
        XCTAssertEqual(AppAction<Void, Void>.chatInterfaceFreezeAlert.name, "chatInterface.freezeAlert")
        XCTAssertEqual(AppAction<String, Signal<Peer?, NoError>>.chatInterfaceResolveUsername.name, "chatInterface.resolveUsername")
        XCTAssertEqual(AppAction<(PeerId, Bool, GroupCallSummary), Signal<GroupCallPanelData?, GetCurrentGroupCallError>>.chatInterfaceMakeGroupCallPanelData.name, "chatInterface.makeGroupCallPanelData")
        XCTAssertEqual(AppAction<(ChatInterfaceTempState, PeerId, Int64?), Void>.chatInterfaceSetTempState.name, "chatInterface.setTempState")
        XCTAssertEqual(AppAction<Void, InputSources>.chatInterfaceInputSource.name, "chatInterface.inputSource")
        XCTAssertEqual(AppAction<(ReplyMarkupButtonAction.PeerTypes, String), Void>.chatInterfaceShareSwitchInlineQuery.name, "chatInterface.shareSwitchInlineQuery")
        XCTAssertEqual(AppAction<(String, EnginePeer, MessageActionUrlAuthResult.ClientData?, MessageActionUrlAuthResult.Flags, MessageActionUrlSubject, [String]?, EnginePeer.Id?), Void>.chatInterfaceShowLoginWidgetConfirmation.name, "chatInterface.showLoginWidgetConfirmation")
        XCTAssertEqual(AppAction<String, ChatInterfaceInAppLink>.chatInterfaceUrlPreviewInAppLink.name, "chatInterface.urlPreviewInAppLink")
        XCTAssertEqual(AppAction<Void, Signal<Bool, NoError>>.chatInterfaceNewsFeedEnabled.name, "chatInterface.newsFeedEnabled")
        if #available(macOS 10.15, *) {
            XCTAssertEqual(AppAction<Void, (any ChatWalletContext)?>.chatInputWalletContext.name, "chatInput.walletContext")
            XCTAssertEqual(AppAction<(any ChatWalletContext, ChatWalletSendRecipient, ChatWalletSendHandlers), ModalViewController?>.chatInputMakeWalletSendController.name, "chatInput.makeWalletSendController")
            XCTAssertEqual(AppAction<(any ChatWalletContext, ChatWalletSendRecipient, ChatWalletSendHandlers, AnalyticsContext), ModalViewController?>.chatInputMakeWalletSendControllerWithContext.name, "chatInput.makeWalletSendControllerWithContext")
        }
        XCTAssertEqual(AppAction<ChatInterfaceState.ChannelSuggestPost, ChatAccessoryModel>.chatInputMakeSuggestPostPanelModel.name, "chatInput.makeSuggestPostPanelModel")
        XCTAssertEqual(AppAction<(TelegramMediaWebpage, String), ChatAccessoryModel>.chatInputMakeUrlPreviewModel.name, "chatInput.makeUrlPreviewModel")
        XCTAssertEqual(AppAction<ChatEditState, ChatAccessoryModel>.chatInputMakeEditMessageModel.name, "chatInput.makeEditMessageModel")
        XCTAssertEqual(AppAction<([Message], Bool), ChatAccessoryModel>.chatInputMakeForwardPanelModel.name, "chatInput.makeForwardPanelModel")
        XCTAssertEqual(AppAction<[Message], ModalViewController?>.chatInputMakeForwardMessagesModal.name, "chatInput.makeForwardMessagesModal")
        XCTAssertEqual(AppAction<(String?, String, ChatTextInputState, (NSAttributedString) -> Void, (NSAttributedString) -> Void), ModalViewController?>.chatInputMakeTranslateModal.name, "chatInput.makeTranslateModal")
        XCTAssertEqual(AppAction<(String?, String, ChatTextInputState, PeerId?, AnalyticsContext, (NSAttributedString) -> Void, (NSAttributedString) -> Void), ModalViewController?>.chatInputMakeTranslateModalWithContext.name, "chatInput.makeTranslateModalWithContext")
        XCTAssertEqual(AppAction<(String?, String, String, [MessageTextEntity], [Block], ([Block]) -> Void), ModalViewController?>.chatInputMakeRichTranslateModal.name, "chatInput.makeRichTranslateModal")
        XCTAssertEqual(AppAction<(String?, String, String, [MessageTextEntity], [Block], AnalyticsContext, ([Block]) -> Void), ModalViewController?>.chatInputMakeRichTranslateModalWithContext.name, "chatInput.makeRichTranslateModalWithContext")
        XCTAssertEqual(AppAction<(PeerId?, [ChatInputStickerPackPreviewSource]), ModalViewController?>.chatInputMakeStickerPackPreview.name, "chatInput.makeStickerPackPreview")
        XCTAssertEqual(AppAction<((StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, (String, CGRect?) -> Void), ViewController?>.chatInputMakeEmojiPicker.name, "chatInput.makeEmojiPicker")
        XCTAssertEqual(AppAction<(AnalyticsContext, (StickerPackItem, StarGift.UniqueGift?, StickerPackCollectionInfo?, Int32?, NSRect?) -> Void, (String, CGRect?) -> Void), ViewController?>.chatInputMakeEmojiPickerWithContext.name, "chatInput.makeEmojiPickerWithContext")

        AppActions.register(.chatPanelsMeUrlHost) { _, _ in "t.me" }
        AppActions.register(.chatAgentPairedInlineBot) { _, _ in .single(nil) }
        AppActions.register(.chatInterfaceNewsFeedEnabled) { _, _ in .single(true) }
        AppActions.register(.chatInputMakeForwardMessagesModal) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.chatPanelsMeUrlHost))
        XCTAssertTrue(AppActions.isRegistered(.chatAgentPairedInlineBot))
        XCTAssertTrue(AppActions.isRegistered(.chatInterfaceNewsFeedEnabled))
        XCTAssertTrue(AppActions.isRegistered(.chatInputMakeForwardMessagesModal))
    }
}
