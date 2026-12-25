import PlatformServices
import XCTest
import AppAnalytics
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import WebAppUI
import InputDataUI

#if canImport(LoomAppKit)
import Cocoa
import LoomAppKit

final class BrowserPageSignalTests: XCTestCase {
    private enum Phase { case waiting, finished }

    func testFinishingARequestDisposesItsSignalBeforeDismissingThePrompt() {
        _ = NSApplication.shared
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 160, height: 120), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var events: [String] = []
        let request = BrowserPageRequest<Phase>(window: window, canPresent: { true }, phase: .waiting, terminalPhase: .finished)
        request.startStep(.waiting, signal: {
            Signal<Int, NoError> { _ in ActionDisposable { events.append("dispose") } }
        })
        request.dismissPrompt = { events.append("dismiss") }
        request.finish { presenter in
            XCTAssertTrue(presenter === window)
            events.append("respond")
        }
        XCTAssertEqual(events, ["dispose", "dismiss", "respond"])
    }
}
#endif

final class BrowserAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.browserClassifyLink)
        AppActions.unregister(.browserOpenLink)
        AppActions.unregister(.browserResolveInstantView)
        AppActions.unregister(.browserShareInlineQuery)
        AppActions.unregister(.browserShareViaCallback)
        AppActions.unregister(.browserOpenPeerInfo)
        AppActions.unregister(.browserOpenChat)
        AppActions.unregister(.browserOpenInvoice)
        AppActions.unregister(.browserShowLoginWidget)
        AppActions.unregister(.browserShowSavedToDownloads)
        AppActions.unregister(.browserUploadStory)
        AppActions.unregister(.browserSelectPeerForWebView)
        super.tearDown()
    }

    func testBrowserAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<String, BrowserLinkKind>.browserClassifyLink.name, "browser.classifyLink")
        XCTAssertEqual(AppAction<(String, PlatformWindow?, Bool, () -> Void), Void>.browserOpenLink.name, "browser.openLink")
        XCTAssertEqual(AppAction<String, Signal<TelegramMediaWebpage?, NoError>>.browserResolveInstantView.name, "browser.resolveInstantView")
        XCTAssertEqual(AppAction<(String, [String]?, PeerId?, () -> Void), Void>.browserShareInlineQuery.name, "browser.shareInlineQuery")
        XCTAssertEqual(AppAction<(PlatformWindow, ([PeerId]) -> Void), Void>.browserShareViaCallback.name, "browser.shareViaCallback")
        XCTAssertEqual(AppAction<PeerId, Void>.browserOpenPeerInfo.name, "browser.openPeerInfo")
        XCTAssertEqual(AppAction<(PeerId, AnalyticsContext), Void>.browserOpenChat.name, "browser.openChat")
        XCTAssertEqual(AppAction<(TelegramMediaInvoice, String, PlatformWindow, AnalyticsContext, (String) -> Void), Void>.browserOpenInvoice.name, "browser.openInvoice")
        XCTAssertEqual(AppAction<(String, Peer, MessageActionUrlAuthResult.ClientData?, MessageActionUrlAuthResult.Flags, [String]?, EnginePeer.Id?, String, String?, (BrowserLoginWidgetResult) -> Void), Void>.browserShowLoginWidget.name, "browser.showLoginWidget")
        XCTAssertEqual(AppAction<(PlatformWindow, String, () -> Void), Void>.browserShowSavedToDownloads.name, "browser.showSavedToDownloads")
        XCTAssertEqual(AppAction<(String, Peer, String?, PlatformWindow), Void>.browserUploadStory.name, "browser.uploadStory")
        XCTAssertEqual(AppAction<(ReplyMarkupButtonRequestPeerType, PeerId, String, Int32, Int32, PlatformWindow, (Bool) -> Void), Void>.browserSelectPeerForWebView.name, "browser.selectPeerForWebView")
        AppActions.register(.browserClassifyLink) { _, _ in .other }
        AppActions.register(.browserOpenLink) { _, _ in }
        AppActions.register(.browserResolveInstantView) { _, _ in .single(nil) }
        AppActions.register(.browserShareInlineQuery) { _, _ in }
        AppActions.register(.browserShareViaCallback) { _, _ in }
        AppActions.register(.browserOpenPeerInfo) { _, _ in }
        AppActions.register(.browserOpenChat) { _, _ in }
        AppActions.register(.browserOpenInvoice) { _, _ in }
        AppActions.register(.browserShowLoginWidget) { _, _ in }
        AppActions.register(.browserShowSavedToDownloads) { _, _ in }
        AppActions.register(.browserUploadStory) { _, _ in }
        AppActions.register(.browserSelectPeerForWebView) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.browserClassifyLink))
        XCTAssertTrue(AppActions.isRegistered(.browserOpenLink))
        XCTAssertTrue(AppActions.isRegistered(.browserResolveInstantView))
        XCTAssertTrue(AppActions.isRegistered(.browserShareInlineQuery))
        XCTAssertTrue(AppActions.isRegistered(.browserShareViaCallback))
        XCTAssertTrue(AppActions.isRegistered(.browserOpenPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.browserOpenChat))
        XCTAssertTrue(AppActions.isRegistered(.browserOpenInvoice))
        XCTAssertTrue(AppActions.isRegistered(.browserShowLoginWidget))
        XCTAssertTrue(AppActions.isRegistered(.browserShowSavedToDownloads))
        XCTAssertTrue(AppActions.isRegistered(.browserUploadStory))
        XCTAssertTrue(AppActions.isRegistered(.browserSelectPeerForWebView))
    }
}
