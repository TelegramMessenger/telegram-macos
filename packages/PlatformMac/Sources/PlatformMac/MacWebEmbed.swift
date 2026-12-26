import PlatformServices
import WebKit

final class InstantPageWebView: WKWebView, PlatformWebEmbedPage {
    var host: PlatformHost { self }
    fileprivate var enableScrolling = true
    fileprivate var policy: WebEmbedPolicy?

    deinit { configuration.userContentController.removeScriptMessageHandler(forName: "performAction") }

    override func scrollWheel(with event: NSEvent) {
        if enableScrolling || event.scrollingDeltaX != 0 {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }
}

struct InstantPageWebEmbed {
    let webView: InstantPageWebView

    init(_ embed: PlatformWebEmbed) {
        let js = "var TelegramWebviewProxyProto = function() {}; " +
            "TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) { " +
            "window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData}); " +
            "}; " +
            "var TelegramWebviewProxy = new TelegramWebviewProxyProto();"
        let policy = WebEmbedPolicy(embed)
        let configuration = WKWebViewConfiguration.sharingAppLifetimeProcessPool()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false; embed.restrict(configuration)
        let userController = WKUserContentController()
        userController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        userController.add(policy, name: "performAction")
        configuration.userContentController = userController

        webView = InstantPageWebView(frame: .zero, configuration: configuration)
        (webView.policy, webView.navigationDelegate, webView.enableScrolling) = (policy, policy, embed.scrolls)
        if let html = embed.html {
            webView.loadHTMLString(html, baseURL: nil)
        } else if let url = embed.url.flatMap(URL.init(string:)) {
            var request = URLRequest(url: url)
            if let scheme = url.scheme, let host = url.host { request.setValue("\(scheme)://\(host)", forHTTPHeaderField: "Referer") }
            webView.load(request)
        }
    }
}

private final class WebEmbedPolicy: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private let embed: PlatformWebEmbed

    init(_ embed: PlatformWebEmbed) { self.embed = embed }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        embed.decide(PlatformWebNavigation(url: navigationAction.request.url, isLink: navigationAction.navigationType == .linkActivated, window: webView.window)) {
            decisionHandler($0 ? .allow : .cancel)
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              let event = body["eventName"] as? String, let data = body["eventData"] as? String else { return }
        embed.receive(event, data)
    }
}
