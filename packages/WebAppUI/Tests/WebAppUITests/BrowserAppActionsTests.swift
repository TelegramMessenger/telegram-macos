import Cocoa
import XCTest
import AppAnalytics
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
@testable import WebAppUI

final class BrowserAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.browserClassifyLink)
        AppActions.unregister(.browserOpenLink)
        AppActions.unregister(.browserResolveInstantView)
        AppActions.unregister(.browserShareInlineQuery)
        AppActions.unregister(.browserShareLink)
        AppActions.unregister(.browserShareViaCallback)
        AppActions.unregister(.browserOpenPeerInfo)
        AppActions.unregister(.browserOpenChat)
        AppActions.unregister(.browserOpenPremiumBoarding)
        AppActions.unregister(.browserOpenInvoice)
        AppActions.unregister(.browserShowLoginWidget)
        AppActions.unregister(.browserMakeRecommendedAppItem)
        AppActions.unregister(.browserMakeInstantViewPage)
        AppActions.unregister(.browserShowSavedToDownloads)
        AppActions.unregister(.browserUploadStory)
        AppActions.unregister(.browserSelectPeerForWebView)
        AppActions.unregister(.browserMakeShareChatContextResultModal)
        super.tearDown()
    }

    func testBrowserAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<String, BrowserLinkKind>.browserClassifyLink.name, "browser.classifyLink")
        XCTAssertEqual(AppAction<(String, Window?, Bool, () -> Void), Void>.browserOpenLink.name, "browser.openLink")
        XCTAssertEqual(AppAction<String, Signal<TelegramMediaWebpage?, NoError>>.browserResolveInstantView.name, "browser.resolveInstantView")
        XCTAssertEqual(AppAction<(String, [String]?, PeerId?, () -> Void), Void>.browserShareInlineQuery.name, "browser.shareInlineQuery")
        XCTAssertEqual(AppAction<(String, Window), Void>.browserShareLink.name, "browser.shareLink")
        XCTAssertEqual(AppAction<(Window, ([PeerId]) -> Void), Void>.browserShareViaCallback.name, "browser.shareViaCallback")
        XCTAssertEqual(AppAction<PeerId, Void>.browserOpenPeerInfo.name, "browser.openPeerInfo")
        XCTAssertEqual(AppAction<(PeerId, AnalyticsContext), Void>.browserOpenChat.name, "browser.openChat")
        XCTAssertEqual(AppAction<Window, Void>.browserOpenPremiumBoarding.name, "browser.openPremiumBoarding")
        XCTAssertEqual(AppAction<(TelegramMediaInvoice, String, Window, AnalyticsContext, (String) -> Void), Void>.browserOpenInvoice.name, "browser.openInvoice")
        XCTAssertEqual(AppAction<(String, Peer, MessageActionUrlAuthResult.ClientData?, MessageActionUrlAuthResult.Flags, [String]?, EnginePeer.Id?, String, String?, (BrowserLoginWidgetResult) -> Void), Void>.browserShowLoginWidget.name, "browser.showLoginWidget")
        XCTAssertEqual(AppAction<(TelegramUser, CGImage?, () -> Void), ContextMenuItem?>.browserMakeRecommendedAppItem.name, "browser.makeRecommendedAppItem")
        XCTAssertEqual(AppAction<(TelegramMediaWebpage, String, String?, BrowserLinkManager), (ViewController & BrowserPage)?>.browserMakeInstantViewPage.name, "browser.makeInstantViewPage")
        XCTAssertEqual(AppAction<(Window, NSAttributedString, () -> Void), Void>.browserShowSavedToDownloads.name, "browser.showSavedToDownloads")
        XCTAssertEqual(AppAction<(String, Peer, String?, Window), Void>.browserUploadStory.name, "browser.uploadStory")
        XCTAssertEqual(AppAction<(ReplyMarkupButtonRequestPeerType, PeerId, String, Int32, Int32, Window, (Bool) -> Void), Void>.browserSelectPeerForWebView.name, "browser.selectPeerForWebView")
        XCTAssertEqual(AppAction<(PreparedInlineMessage, AnalyticsContext, (BrowserPreparedShareResult) -> Void), ModalViewController?>.browserMakeShareChatContextResultModal.name, "browser.makeShareChatContextResultModal")
        AppActions.register(.browserClassifyLink) { _, _ in .other }
        AppActions.register(.browserOpenLink) { _, _ in }
        AppActions.register(.browserResolveInstantView) { _, _ in .single(nil) }
        AppActions.register(.browserShareInlineQuery) { _, _ in }
        AppActions.register(.browserShareLink) { _, _ in }
        AppActions.register(.browserShareViaCallback) { _, _ in }
        AppActions.register(.browserOpenPeerInfo) { _, _ in }
        AppActions.register(.browserOpenChat) { _, _ in }
        AppActions.register(.browserOpenPremiumBoarding) { _, _ in }
        AppActions.register(.browserOpenInvoice) { _, _ in }
        AppActions.register(.browserShowLoginWidget) { _, _ in }
        AppActions.register(.browserMakeRecommendedAppItem) { _, _ in nil }
        AppActions.register(.browserShowSavedToDownloads) { _, _ in }
        AppActions.register(.browserUploadStory) { _, _ in }
        AppActions.register(.browserSelectPeerForWebView) { _, _ in }
        AppActions.register(.browserMakeShareChatContextResultModal) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.browserClassifyLink))
        XCTAssertTrue(AppActions.isRegistered(.browserOpenLink))
        XCTAssertTrue(AppActions.isRegistered(.browserResolveInstantView))
        XCTAssertTrue(AppActions.isRegistered(.browserShareInlineQuery))
        XCTAssertTrue(AppActions.isRegistered(.browserShareLink))
        XCTAssertTrue(AppActions.isRegistered(.browserShareViaCallback))
        XCTAssertTrue(AppActions.isRegistered(.browserOpenPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.browserOpenChat))
        XCTAssertTrue(AppActions.isRegistered(.browserOpenPremiumBoarding))
        XCTAssertTrue(AppActions.isRegistered(.browserOpenInvoice))
        XCTAssertTrue(AppActions.isRegistered(.browserShowLoginWidget))
        XCTAssertTrue(AppActions.isRegistered(.browserMakeRecommendedAppItem))
        XCTAssertTrue(AppActions.isRegistered(.browserShowSavedToDownloads))
        XCTAssertTrue(AppActions.isRegistered(.browserUploadStory))
        XCTAssertTrue(AppActions.isRegistered(.browserSelectPeerForWebView))
        XCTAssertTrue(AppActions.isRegistered(.browserMakeShareChatContextResultModal))
    }
}
