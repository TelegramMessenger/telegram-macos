import Foundation

package enum WebAppBridgeSecurity {
    package static let eventProxySource = "var TelegramWebviewProxyProto = function() {}; " +
        "TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) { " +
        "window.webkit.messageHandlers.performAction.postMessage({'eventName': eventName, 'eventData': eventData}); " +
        "}; " +
        "var TelegramWebviewProxy = new TelegramWebviewProxyProto();"

    package static let loginProxySource = """
    var TelegramWebviewProxyProto = function() {};
    TelegramWebviewProxyProto.prototype.postEvent = function(eventName, eventData) {
        if (eventName !== "oauth_request") return;
        var url = null;
        if (typeof eventData === "string" && eventData.length <= 65536) {
            try {
                var data = JSON.parse(eventData);
                if (data && typeof data.url === "string") url = data.url;
            } catch (_) {}
        }
        window.webkit.messageHandlers.performAction.postMessage({eventName: eventName, url: url});
    };
    var TelegramWebviewProxy = new TelegramWebviewProxyProto();
    """

    package static func worksWhileHidden(_ event: String) -> Bool { var r = miniAppCall(41) { $0.str(event) }; return r?.bool() ?? false }
    static func isSensitive(_ event: String) -> Bool { var r = miniAppCall(24) { $0.str(event) }; return r?.bool() ?? false }
    package static func origin(url: URL) -> String? { origin(scheme: url.scheme, host: url.host, port: url.port) }
    package static func origin(scheme: String?, host: String?, port: Int?) -> String? {
        var r = miniAppCall(25) { $0.optStr(scheme); $0.optStr(host); $0.optI64(port.map(Int64.init)) }; return r?.optStr()
    }
    package static func javaScriptString(_ value: String) -> String { var r = miniAppCall(27) { $0.str(value) }; return r?.str() ?? "\"\"" }
    package static func responseScript(event: String, data: String?, sameOrigin: Bool, origin: String?) -> String? {
        var r = miniAppCall(28) { $0.str(event); $0.optStr(data); $0.bool(sameOrigin); $0.optStr(origin) }; return r?.optStr()
    }
    package static func accepts(event: String, sameOrigin: Bool, mainFrame: Bool, trustedOrigins: [String], messageOrigin: String?, currentOrigin: String?) -> Bool {
        var r = miniAppCall(29) { $0.str(event); $0.bool(sameOrigin); $0.bool(mainFrame); $0.strList(trustedOrigins); $0.optStr(messageOrigin); $0.optStr(currentOrigin) }
        return r?.bool() ?? false
    }
    package static func permitsResponse(event: String, sameOrigin: Bool, trustedOrigins: [String], currentOrigin: String?) -> Bool {
        var r = miniAppCall(30) { $0.str(event); $0.bool(sameOrigin); $0.strList(trustedOrigins); $0.optStr(currentOrigin) }
        return r?.bool() ?? false
    }
    static func isWwwCounterpart(of launch: URL, target: URL) -> Bool {
        var r = miniAppCall(26) { for url in [launch, target] { $0.optStr(url.scheme); $0.optStr(url.host); $0.optI64(url.port.map(Int64.init)) } }; return r?.bool() ?? false
    }
    static func rejection(event: String, payload: MiniAppPayload?) -> (name: String, data: String)? {
        guard var r = miniAppCall(31, payload: payload, { $0.str(event) }), r.u8() == 1 else { return nil }; return r.event()
    }
    static func rejection(event: String, eventData: [String: Any]?) -> (name: String, data: String)? {
        rejection(event: event, payload: MiniAppPayload(dictionary: eventData))
    }
    package static func rejectionScript(event: String, payload: MiniAppPayload?, sameOrigin: Bool, mainFrame: Bool, senderOrigin: String?) -> String? {
        var r = miniAppCall(32, payload: payload) { $0.str(event); $0.bool(sameOrigin); $0.bool(mainFrame); $0.optStr(senderOrigin) }; return r?.optStr()
    }
    package static func rejectionScript(event: String, eventData: [String: Any]?, sameOrigin: Bool, mainFrame: Bool, senderOrigin: String?) -> String? {
        rejectionScript(event: event, payload: MiniAppPayload(dictionary: eventData), sameOrigin: sameOrigin, mainFrame: mainFrame, senderOrigin: senderOrigin)
    }
}

package final class WebAppTrustedOrigin {
    private let launchUrl: URL?
    private let followsRedirects: Bool
    package let launchOrigin: String?
    private(set) var adoptedOrigin: String?
    private(set) var isPinned = false
    private weak var initialNavigation: AnyObject?
    private var redirectTarget: URL?

    package init(launchUrl: URL?, followsRedirects: Bool) {
        self.launchUrl = launchUrl; self.followsRedirects = followsRedirects
        self.launchOrigin = launchUrl.flatMap { WebAppBridgeSecurity.origin(url: $0) }
    }

    package var origins: [String] { [launchOrigin, adoptedOrigin].compactMap { $0 } }
    package func beginInitialNavigation(_ navigation: AnyObject?) { guard !isPinned else { return }; initialNavigation = navigation; redirectTarget = nil }
    private func isInitial(_ navigation: AnyObject?) -> Bool { guard !isPinned, let navigation, let initialNavigation else { return false }; return navigation === initialNavigation }
    package func redirect(_ navigation: AnyObject?, to url: URL?) { guard isInitial(navigation) else { return }; redirectTarget = url }

    @discardableResult
    package func commit(_ navigation: AnyObject?, url: URL?) -> Bool {
        guard isInitial(navigation) else { return false }
        isPinned = true; initialNavigation = nil
        guard followsRedirects, let launchUrl, let url, let redirectTarget,
              let committed = WebAppBridgeSecurity.origin(url: url), committed == WebAppBridgeSecurity.origin(url: redirectTarget),
              committed != launchOrigin, WebAppBridgeSecurity.isWwwCounterpart(of: launchUrl, target: url) else { return false }
        adoptedOrigin = committed
        return true
    }
}
