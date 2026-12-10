import Cocoa
import Localization
import TelegramUtils
import TelegramMediaImages
import MediaFetchPolicy
import TelegramTheme
import TelegramCore
import SwiftSignalKit
import RangeSet

import TGUIKit
import TelegramContext
import AudioPlayerCore
import WebKit
import LockdownMode
import LockdownDialogs

final class InstantPageWebView : WKWebView {
    
    public var enableScrolling: Bool = true
    
    public override func scrollWheel(with event: NSEvent) {
        if enableScrolling {
            super.scrollWheel(with: event)
        } else {
            if event.scrollingDeltaX != 0 {
                super.scrollWheel(with: event)
            } else {
                super.enclosingScrollView?.scrollWheel(with: event)
            }
        }
    }
}

final class InstantPageWebEmbed: NSObject, WKNavigationDelegate {
    let webView: InstantPageWebView
    private let updateWebEmbedHeight: (CGFloat) -> Void

    init(frame: CGRect, url: String?, html: String?, enableScrolling: Bool, updateWebEmbedHeight: @escaping (CGFloat) -> Void) {
        self.updateWebEmbedHeight = updateWebEmbedHeight
        let js = "var TelegramWebviewProxyProto = function() {}; " +
            "TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) { " +
            "window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData}); " +
            "}; " +
        "var TelegramWebviewProxy = new TelegramWebviewProxyProto();"

        let configuration = WKWebViewConfiguration()
        LockdownMode.applyWebLockdown(to: configuration)
        let userController = WKUserContentController()
        let userScript = WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        userController.addUserScript(userScript)
        configuration.userContentController = userController

        self.webView = InstantPageWebView(frame: CGRect(origin: CGPoint(), size: frame.size), configuration: configuration)
        super.init()

        userController.add(WeakScriptMessageHandler { [weak self] message in
            self?.handleScriptMessage(message)
        }, name: "performAction")

        if let html = html {
            webView.loadHTMLString(html, baseURL: nil)
        } else if let url = url, let parsedUrl = URL(string: url) {
            var request = URLRequest(url: parsedUrl)
            if let scheme = parsedUrl.scheme, let host = parsedUrl.host {
                let referrer = "\(scheme)://\(host)"
                request.setValue(referrer, forHTTPHeaderField: "Referer")
            }
            webView.load(request)
        }
        webView.navigationDelegate = self
        webView.enableScrolling = enableScrolling
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard LockdownMode.effectiveRule(for: .webEmbeds, scope: .extended) != .never else {
            decisionHandler(.cancel)
            return
        }
        guard LockdownMode.effectiveRule(for: .links, scope: .extended) != .allow, navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        guard let window = webView.window as? Window else {
            decisionHandler(.cancel)
            return
        }
        confirmLockdownCategory(for: window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: url.absoluteString, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks, useLoomCaption: true) { confirmed in
            decisionHandler(confirmed && LockdownMode.effectiveRule(for: .webEmbeds, scope: .extended) != .never ? .allow : .cancel)
        }
    }

    private func handleScriptMessage(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else {
            return
        }
        guard message.frameInfo.isMainFrame else {
            return
        }

        guard let eventName = body["eventName"] as? String, let eventString = body["eventData"] as? String else {
            return
        }

        guard let eventData = eventString.data(using: .utf8) else {
            return
        }

        guard let dict = (try? JSONSerialization.jsonObject(with: eventData, options: [])) as? [String: Any] else {
            return
        }

        if eventName == "resize_frame", let height = dict["height"] as? Int {
            self.updateWebEmbedHeight(CGFloat(height))
        }
    }
}
