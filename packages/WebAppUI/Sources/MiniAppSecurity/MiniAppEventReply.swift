import Foundation
import TelegramRust

package enum MiniAppEventReply {
    package static func jsonString(_ value: String) -> String {
        var r = miniAppCall(33) { $0.str(value) }; return r?.str() ?? "\"\""
    }

    package static func encodeObject(_ object: [String: Any]) -> String {
        var w = MiniAppWireWriter(); w.u8(34)
        guard w.json(object), let bytes = telegram_mini_app_call(0, w.bytes, w.bytes.count).bytes else { return "{}" }
        var r = MiniAppWireReader(bytes: bytes); return r.str() ?? "{}"
    }

    private static func simple(_ sub: UInt8, _ encode: (inout MiniAppWireWriter) -> Void) -> MiniAppAnswer.Event {
        var r = miniAppCall(40) { $0.u8(sub); encode(&$0) }; return r?.event() ?? ("", "{}")
    }

    package static func themeChanged(hexParams: [String: String]) -> MiniAppAnswer.Event {
        var r = miniAppCall(35) { w in w.u64(UInt64(hexParams.count)); for (k, v) in hexParams { w.str(k); w.str(v) } }
        return r?.event() ?? ("theme_changed", "{\"theme_params\":{}}")
    }
    package static func safeAreaChanged(top: Double, bottom: Double = 0, left: Double = 0, right: Double = 0) -> MiniAppAnswer.Event {
        var r = miniAppCall(36) { $0.bool(false); $0.f64(top); $0.f64(bottom); $0.f64(left); $0.f64(right) }; return r?.event() ?? ("safe_area_changed", "{}")
    }
    package static func contentSafeAreaChanged(top: Double = 0, bottom: Double = 0, left: Double = 0, right: Double = 0) -> MiniAppAnswer.Event {
        var r = miniAppCall(36) { $0.bool(true); $0.f64(top); $0.f64(bottom); $0.f64(left); $0.f64(right) }; return r?.event() ?? ("content_safe_area_changed", "{}")
    }
    package static func fullscreenChanged(_ isFullscreen: Bool) -> MiniAppAnswer.Event { simple(0) { $0.bool(isFullscreen) } }
    package static func popupClosed(buttonId: String?) -> MiniAppAnswer.Event { simple(1) { $0.optStr(buttonId) } }
    package static func biometryInfo(available: Bool, type: String, accessRequested: Bool, accessGranted: Bool, tokenSaved: Bool, deviceId: String?) -> MiniAppAnswer.Event {
        var r = miniAppCall(37) { $0.bool(available); $0.str(type); $0.bool(accessRequested); $0.bool(accessGranted); $0.bool(tokenSaved); $0.optStr(deviceId) }
        return r?.event() ?? ("biometry_info_received", "{}")
    }
    package static func biometryTokenUpdated(status: String) -> MiniAppAnswer.Event { simple(2) { $0.str(status) } }
    package static func biometryAuthRequested(status: String, token: String? = nil) -> MiniAppAnswer.Event { simple(3) { $0.str(status); $0.optStr(token) } }
    package static func fileDownloadRequested(status: String) -> MiniAppAnswer.Event { simple(4) { $0.str(status) } }
    package static func writeAccessRequested(allowed: Bool) -> MiniAppAnswer.Event { simple(5) { $0.bool(allowed) } }
    package static func phoneRequested(sent: Bool) -> MiniAppAnswer.Event { simple(6) { $0.bool(sent) } }
    package static func clipboardTextReceived(requestId: String, text: String?) -> MiniAppAnswer.Event { simple(7) { $0.str(requestId); $0.optStr(text) } }
    package static func storageKeySaved(kind: MiniAppStorageKind, requestId: String) -> MiniAppAnswer.Event { simple(8) { $0.u8(kind.wire); $0.str(requestId) } }
    package static func storageKeyReceived(kind: MiniAppStorageKind, requestId: String, value: String?, canRestore: Bool = false) -> MiniAppAnswer.Event {
        var r = miniAppCall(39) { $0.u8(kind.wire); $0.str(requestId); $0.optStr(value); $0.bool(canRestore) }; return r?.event() ?? (kind.event("key_received"), "{}")
    }
    package static func storageKeyRestored(requestId: String, value: String?) -> MiniAppAnswer.Event { simple(9) { $0.str(requestId); $0.optStr(value) } }
    package static func storageCleared(kind: MiniAppStorageKind, requestId: String) -> MiniAppAnswer.Event { simple(10) { $0.u8(kind.wire); $0.str(requestId) } }
    package static func storageFailed(kind: MiniAppStorageKind, requestId: String, error: MiniAppStorageFailure) -> MiniAppAnswer.Event {
        simple(11) { $0.u8(kind.wire); $0.str(requestId); $0.u8(error.wire) }
    }
    package static func customMethodInvoked(requestId: String, resultJSON: String) -> MiniAppAnswer.Event {
        var r = miniAppCall(38) { $0.str(requestId); $0.str(resultJSON) }; return r?.event() ?? ("custom_method_invoked", "{}")
    }
    package static func customMethodFailed(requestId: String, error: String = "UNKNOWN_ERROR") -> MiniAppAnswer.Event { simple(12) { $0.str(requestId); $0.str(error) } }
    package static func invoiceClosed(slug: String, status: String) -> MiniAppAnswer.Event { simple(13) { $0.str(slug); $0.str(status) } }
    package static func requestedChat(requestId: String, sent: Bool) -> MiniAppAnswer.Event { simple(14) { $0.str(requestId); $0.bool(sent) } }
    package static func preparedMessageFailed(error: MiniAppAnswer.ShareFailure) -> MiniAppAnswer.Event { simple(15) { $0.str(error.rawValue) } }
    package static func emojiStatusFailed(error: MiniAppEmojiStatusParameters.Failure) -> MiniAppAnswer.Event { simple(16) { $0.str(error.rawValue) } }
    package static func emojiStatusAccessRequested(status: String) -> MiniAppAnswer.Event { simple(17) { $0.str(status) } }
}
