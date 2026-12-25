import Foundation

package enum MiniAppEventReply {
    package static func jsonString(_ value: String) -> String {
        var out = "\""
        out.reserveCapacity(value.utf8.count + 2)
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x22: out += "\\\""
            case 0x5c: out += "\\\\"
            case 0x08: out += "\\b"
            case 0x0c: out += "\\f"
            case 0x0a: out += "\\n"
            case 0x0d: out += "\\r"
            case 0x09: out += "\\t"
            case 0x2028: out += "\\u2028"
            case 0x2029: out += "\\u2029"
            case 0x00 ..< 0x20:
                let hex = String(scalar.value, radix: 16, uppercase: false)
                out += hex.count == 1 ? "\\u000" + hex : "\\u00" + hex
            default: out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
        return out
    }

    package static func encodeObject(_ object: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else { return "{}" }
        guard string.unicodeScalars.contains(where: { $0.value == 0x2028 || $0.value == 0x2029 }) else { return string }
        return string.replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    private static func jsonNumber(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if value == value.rounded(.towardZero), let intValue = Int64(exactly: value) { return String(intValue) }
        return String(value)
    }

    private static func insets(_ top: Double, _ bottom: Double, _ left: Double, _ right: Double) -> String {
        "{\"bottom\":\(jsonNumber(bottom)),\"left\":\(jsonNumber(left)),\"right\":\(jsonNumber(right)),\"top\":\(jsonNumber(top))}"
    }

    package static func themeChanged(hexParams: [String: String]) -> MiniAppAnswer.Event {
        let sortedKeys = hexParams.keys.sorted()
        var inner = "{"
        inner.reserveCapacity(sortedKeys.count * 36 + 2)
        for (index, key) in sortedKeys.enumerated() {
            if index > 0 { inner += "," }
            inner += jsonString(key) + ":" + jsonString(hexParams[key] ?? "")
        }
        return ("theme_changed", "{\"theme_params\":" + inner + "}}")
    }

    package static func safeAreaChanged(top: Double, bottom: Double = 0, left: Double = 0, right: Double = 0) -> MiniAppAnswer.Event {
        ("safe_area_changed", insets(top, bottom, left, right))
    }

    package static func contentSafeAreaChanged(top: Double = 0, bottom: Double = 0, left: Double = 0, right: Double = 0) -> MiniAppAnswer.Event {
        ("content_safe_area_changed", insets(top, bottom, left, right))
    }

    package static func fullscreenChanged(_ isFullscreen: Bool) -> MiniAppAnswer.Event {
        ("fullscreen_changed", isFullscreen ? "{\"is_fullscreen\":true}" : "{\"is_fullscreen\":false}")
    }

    package static func popupClosed(buttonId: String?) -> MiniAppAnswer.Event {
        ("popup_closed", buttonId.map { "{\"button_id\":\(jsonString($0))}" } ?? "{}")
    }

    package static func biometryInfo(available: Bool, type: String, accessRequested: Bool, accessGranted: Bool, tokenSaved: Bool, deviceId: String?) -> MiniAppAnswer.Event {
        ("biometry_info_received", "{\"access_granted\":\(accessGranted),\"access_requested\":\(accessRequested),\"available\":\(available),\"device_id\":\(jsonString(deviceId ?? "")),\"token_saved\":\(tokenSaved),\"type\":\(jsonString(type))}")
    }

    package static func biometryTokenUpdated(status: String) -> MiniAppAnswer.Event { ("biometry_token_updated", "{\"status\":\(jsonString(status))}") }
    package static func biometryAuthRequested(status: String, token: String? = nil) -> MiniAppAnswer.Event {
        ("biometry_auth_requested", token.map { "{\"status\":\(jsonString(status)),\"token\":\(jsonString($0))}" } ?? "{\"status\":\(jsonString(status))}")
    }
    package static func fileDownloadRequested(status: String) -> MiniAppAnswer.Event { ("file_download_requested", "{\"status\":\(jsonString(status))}") }
    package static func writeAccessRequested(allowed: Bool) -> MiniAppAnswer.Event { ("write_access_requested", allowed ? "{\"status\":\"allowed\"}" : "{\"status\":\"cancelled\"}") }
    package static func phoneRequested(sent: Bool) -> MiniAppAnswer.Event { ("phone_requested", sent ? "{\"status\":\"sent\"}" : "{\"status\":\"cancelled\"}") }
    package static func clipboardTextReceived(requestId: String, text: String?) -> MiniAppAnswer.Event {
        ("clipboard_text_received", text.map { "{\"data\":\(jsonString($0)),\"req_id\":\(jsonString(requestId))}" } ?? "{\"req_id\":\(jsonString(requestId))}")
    }
    package static func storageKeySaved(kind: MiniAppStorageKind, requestId: String) -> MiniAppAnswer.Event { (kind.event("key_saved"), "{\"req_id\":\(jsonString(requestId))}") }
    package static func storageKeyReceived(kind: MiniAppStorageKind, requestId: String, value: String?, canRestore: Bool = false) -> MiniAppAnswer.Event {
        let encoded = value.map(jsonString) ?? "null"
        let prefix = canRestore ? "\"can_restore\":true," : ""
        return (kind.event("key_received"), "{\(prefix)\"req_id\":\(jsonString(requestId)),\"value\":\(encoded)}")
    }
    package static func storageKeyRestored(requestId: String, value: String?) -> MiniAppAnswer.Event {
        ("secure_storage_key_restored", "{\"req_id\":\(jsonString(requestId)),\"value\":\(value.map(jsonString) ?? "null")}")
    }
    package static func storageCleared(kind: MiniAppStorageKind, requestId: String) -> MiniAppAnswer.Event { (kind.event("cleared"), "{\"req_id\":\(jsonString(requestId))}") }
    package static func storageFailed(kind: MiniAppStorageKind, requestId: String, error: MiniAppStorageFailure) -> MiniAppAnswer.Event {
        (kind.event("failed"), "{\"error\":\(jsonString(error.rawValue)),\"req_id\":\(jsonString(requestId))}")
    }
    package static func customMethodInvoked(requestId: String, resultJSON: String) -> MiniAppAnswer.Event {
        let parsed = resultJSON.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0, options: [.fragmentsAllowed]) } ?? [String: Any]()
        return ("custom_method_invoked", encodeObject(["req_id": requestId, "result": parsed]))
    }
    package static func customMethodFailed(requestId: String, error: String = "UNKNOWN_ERROR") -> MiniAppAnswer.Event {
        ("custom_method_invoked", "{\"error\":\(jsonString(error)),\"req_id\":\(jsonString(requestId))}")
    }
    package static func invoiceClosed(slug: String, status: String) -> MiniAppAnswer.Event { ("invoice_closed", "{\"slug\":\(jsonString(slug)),\"status\":\(jsonString(status))}") }
    package static func requestedChat(requestId: String, sent: Bool) -> MiniAppAnswer.Event { (sent ? "requested_chat_sent" : "requested_chat_failed", "{\"req_id\":\(jsonString(requestId))}") }
    package static func preparedMessageFailed(error: MiniAppAnswer.ShareFailure) -> MiniAppAnswer.Event { ("prepared_message_failed", "{\"error\":\(jsonString(error.rawValue))}") }
    package static func emojiStatusFailed(error: MiniAppEmojiStatusParameters.Failure) -> MiniAppAnswer.Event { ("emoji_status_failed", "{\"error\":\(jsonString(error.rawValue))}") }
    package static func emojiStatusAccessRequested(status: String) -> MiniAppAnswer.Event { ("emoji_status_access_requested", "{\"status\":\(jsonString(status))}") }
}
