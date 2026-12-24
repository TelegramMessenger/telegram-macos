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

    static func isSensitive(_ event: String) -> Bool {
        return event.hasPrefix("web_app_biometry_") || event.hasPrefix("web_app_secure_storage_") || event.hasPrefix("web_app_device_storage_") || event.hasPrefix("biometry_") || event.hasPrefix("secure_storage_") || event.hasPrefix("device_storage_") || [
            "web_app_read_text_from_clipboard", "clipboard_text_received",
            "web_app_request_phone", "phone_requested",
            "web_app_invoke_custom_method", "custom_method_invoked",
            "web_app_request_location", "location_requested", "web_app_check_location", "location_checked", "web_app_open_location_settings",
            "web_app_request_write_access", "write_access_requested",
            "web_app_data_send", "web_app_switch_inline_query", "web_app_open_tg_link", "web_app_open_invoice", "invoice_closed",
            "web_app_share_to_story", "web_app_set_emoji_status", "emoji_status_set", "emoji_status_failed",
            "web_app_request_emoji_status_access", "emoji_status_access_requested",
            "web_app_request_file_download", "file_download_requested",
            "web_app_send_prepared_message", "prepared_message_sent", "prepared_message_failed",
            "web_app_verify_age", "web_app_request_chat", "requested_chat_sent", "requested_chat_failed"
        ].contains(event)
    }

    package static func origin(url: URL) -> String? {
        return origin(scheme: url.scheme, host: url.host, port: url.port)
    }

    package static func origin(scheme: String?, host: String?, port: Int?) -> String? {
        guard let scheme = scheme?.lowercased(), scheme == "https" || scheme == "http", var host = host?.lowercased(), !host.isEmpty else { return nil }
        if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
        if let port, !(scheme == "http" && port == 80), !(scheme == "https" && port == 443) {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    package static func javaScriptString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]), let string = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(string.dropFirst().dropLast())
    }

    package static func responseScript(event: String, data: String?, sameOrigin: Bool, origin: String?) -> String? {
        let script = "window.TelegramGameProxy.receiveEvent(\(javaScriptString(event)), \(data ?? "null"))"
        guard sameOrigin || isSensitive(event) else { return script }
        guard let origin else { return nil }
        return "if (window.location.origin === \(javaScriptString(origin))) { \(script) }"
    }

    package static func accepts(event: String, sameOrigin: Bool, mainFrame: Bool, trustedOrigins: [String], messageOrigin: String?, currentOrigin: String?) -> Bool {
        guard mainFrame else { return false }
        guard sameOrigin || isSensitive(event) else { return true }
        guard let messageOrigin, trustedOrigins.contains(messageOrigin), currentOrigin == messageOrigin else { return false }
        return true
    }

    package static func permitsResponse(event: String, sameOrigin: Bool, trustedOrigins: [String], currentOrigin: String?) -> Bool {
        guard sameOrigin || isSensitive(event) else { return true }
        guard let currentOrigin, trustedOrigins.contains(currentOrigin) else { return false }
        return true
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
        self.launchUrl = launchUrl
        self.followsRedirects = followsRedirects
        self.launchOrigin = launchUrl.flatMap { WebAppBridgeSecurity.origin(url: $0) }
    }

    package var origins: [String] {
        return [launchOrigin, adoptedOrigin].compactMap { $0 }
    }

    package func beginInitialNavigation(_ navigation: AnyObject?) {
        guard !isPinned else { return }
        initialNavigation = navigation
        redirectTarget = nil
    }

    private func isInitial(_ navigation: AnyObject?) -> Bool {
        guard !isPinned, let navigation, let initialNavigation else { return false }
        return navigation === initialNavigation
    }

    package func redirect(_ navigation: AnyObject?, to url: URL?) {
        guard isInitial(navigation) else { return }
        redirectTarget = url
    }

    @discardableResult
    package func commit(_ navigation: AnyObject?, url: URL?) -> Bool {
        guard isInitial(navigation) else { return false }
        isPinned = true
        initialNavigation = nil
        guard followsRedirects, let launchUrl, let url, let redirectTarget,
              let committed = WebAppBridgeSecurity.origin(url: url), committed == WebAppBridgeSecurity.origin(url: redirectTarget),
              committed != launchOrigin, WebAppBridgeSecurity.isWwwCounterpart(of: launchUrl, target: url) else {
            return false
        }
        adoptedOrigin = committed
        return true
    }
}

extension WebAppBridgeSecurity {
    static func isWwwCounterpart(of launch: URL, target: URL) -> Bool {
        guard let launchScheme = launch.scheme?.lowercased(), launchScheme == "https" || launchScheme == "http",
              target.scheme?.lowercased() == "https",
              let launchHost = launch.host?.lowercased(), !launchHost.isEmpty,
              let targetHost = target.host?.lowercased(), !targetHost.isEmpty,
              targetHost == "www." + launchHost || launchHost == "www." + targetHost else {
            return false
        }
        return (target.port ?? 443) == (launch.port ?? (launchScheme == "https" ? 443 : 80))
    }
}

extension WebAppBridgeSecurity {
    static func rejection(event: String, eventData: [String: Any]?) -> (name: String, data: String)? {
        let requestId = eventData?["req_id"] as? String
        let payload: (String, [String: Any])?
        switch event {
        case "web_app_biometry_request_auth":
            payload = ("biometry_auth_requested", ["status": "failed"])
        case "web_app_biometry_update_token":
            payload = ("biometry_token_updated", ["status": "failed"])
        case "web_app_secure_storage_save_key", "web_app_secure_storage_get_key", "web_app_secure_storage_restore_key", "web_app_secure_storage_clear":
            payload = requestId.map { ("secure_storage_failed", ["req_id": $0, "error": "UNKNOWN_ERROR"]) }
        case "web_app_device_storage_save_key", "web_app_device_storage_get_key", "web_app_device_storage_clear":
            payload = requestId.map { ("device_storage_failed", ["req_id": $0, "error": "UNKNOWN_ERROR"]) }
        case "web_app_read_text_from_clipboard":
            payload = requestId.map { ("clipboard_text_received", ["req_id": $0]) }
        case "web_app_invoke_custom_method":
            payload = requestId.map { ("custom_method_invoked", ["req_id": $0, "error": "UNKNOWN_ERROR"]) }
        case "web_app_request_chat":
            payload = requestId.map { ("requested_chat_failed", ["req_id": $0]) }
        case "web_app_request_phone":
            payload = ("phone_requested", ["status": "cancelled"])
        case "web_app_request_write_access":
            payload = ("write_access_requested", ["status": "cancelled"])
        case "web_app_request_location":
            payload = ("location_requested", ["available": false])
        case "web_app_check_location":
            payload = ("location_checked", ["available": false])
        case "web_app_open_invoice":
            payload = (eventData?["slug"] as? String).map { ("invoice_closed", ["slug": $0, "status": "failed"]) }
        case "web_app_set_emoji_status":
            payload = ("emoji_status_failed", ["error": "UNKNOWN_ERROR"])
        case "web_app_request_emoji_status_access":
            payload = ("emoji_status_access_requested", ["status": "cancelled"])
        case "web_app_request_file_download":
            payload = ("file_download_requested", ["status": "cancelled"])
        case "web_app_send_prepared_message":
            payload = ("prepared_message_failed", ["error": "UNKNOWN_ERROR"])
        default:
            payload = nil
        }
        guard let (name, body) = payload, let data = try? JSONSerialization.data(withJSONObject: body), let string = String(data: data, encoding: .utf8) else { return nil }
        return (name, string)
    }

    package static func rejectionScript(event: String, eventData: [String: Any]?, sameOrigin: Bool, mainFrame: Bool, senderOrigin: String?) -> String? {
        guard !sameOrigin, mainFrame, let senderOrigin, let (name, data) = rejection(event: event, eventData: eventData) else { return nil }
        return "if (window.location.origin === \(javaScriptString(senderOrigin)) && window.TelegramGameProxy && window.TelegramGameProxy.receiveEvent) { window.TelegramGameProxy.receiveEvent(\(javaScriptString(name)), \(data)) }"
    }
}
