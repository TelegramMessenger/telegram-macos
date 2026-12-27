import Foundation
import TelegramRust

package enum MiniAppStorageKind: String, Equatable {
    case device, secure
    package func event(_ suffix: String) -> String { "\(rawValue)_storage_\(suffix)" }
    var wire: UInt8 { self == .device ? 0 : 1 }
}

package enum MiniAppStorageOperation: Equatable {
    case save, get, clear, restore
    var wire: UInt8 { switch self { case .save: 0; case .get: 1; case .clear: 2; case .restore: 3 } }
}

package enum MiniAppStorageFailure: String, Error, Equatable {
    case unknown = "UNKNOWN_ERROR", quota = "QUOTA_EXCEEDED", key = "KEY_INVALID", value = "VALUE_INVALID"
    case storageNotEmpty = "STORAGE_NOT_EMPTY", restoreUnavailable = "RESTORE_UNAVAILABLE", restoreCancelled = "RESTORE_CANCELLED"
    var wire: UInt8 { switch self { case .unknown: 0; case .quota: 1; case .key: 2; case .value: 3; case .storageNotEmpty: 4; case .restoreUnavailable: 5; case .restoreCancelled: 6 } }
    init?(wire: UInt8) {
        switch wire { case 0: self = .unknown; case 1: self = .quota; case 2: self = .key; case 3: self = .value; case 4: self = .storageNotEmpty; case 5: self = .restoreUnavailable; case 6: self = .restoreCancelled; default: return nil }
    }
}

package enum MiniAppStorageDecision: Equatable {
    case ignore
    case fail(requestId: String, error: MiniAppStorageFailure)
    case save(requestId: String, key: String, value: String?)
    case get(requestId: String, key: String)
    case clear(requestId: String)
    case restore(requestId: String, key: String)
}

package enum MiniAppDownloadKind: Equatable {
    case photo, video, file
    package var savedNoticeKind: String { switch self { case .photo: "webPhoto"; case .video: "webVideo"; case .file: "file" } }
    init(wire: UInt8) { switch wire { case 0: self = .photo; case 1: self = .video; default: self = .file } }
}

package enum MiniAppDownloadDecision: Equatable { case ignore, reject, download(url: String, fileName: String, kind: MiniAppDownloadKind) }
package struct MiniAppOpenLink: Equatable { package let url: String, scheme: String; package let tryInstantView: Bool }
package struct MiniAppShareToStory: Equatable { package let mediaUrl: String; package let text: String? }
package struct MiniAppSwitchInline: Equatable { package let inputText: String; package let chatTypes: [String] }
package struct MiniAppCustomMethod: Equatable { package let requestId: String, method: String, params: String }
package enum MiniAppBiometryTokenDecision: Equatable { case ignore, invalid, update(token: String) }

package struct MiniAppPopupButton: Equatable {
    package enum Kind: String, Equatable {
        case `default`, destructive, ok, close, cancel
        init?(wire: UInt8) { switch wire { case 0: self = .default; case 1: self = .destructive; case 2: self = .ok; case 3: self = .close; case 4: self = .cancel; default: return nil } }
    }
    package let id: String; package let kind: Kind; package let title: String?
}

package struct MiniAppPopup: Equatable { package let title: String, message: String; package let buttons: [MiniAppPopupButton] }

package struct MiniAppEmojiStatusParameters: Equatable {
    package enum Failure: String, Error, Equatable {
        case invalidEmoji = "SUGGESTED_EMOJI_INVALID", invalidDuration = "DURATION_INVALID"
        case userDeclined = "USER_DECLINED", serverError = "SERVER_ERROR", unknownError = "UNKNOWN_ERROR"
    }
    package let fileId: Int64; package let duration: Int32?
    package init(fileId: Int64, duration: Int32?) { self.fileId = fileId; self.duration = duration }
    package func expirationDate(timestamp: Int32) -> Result<Int32?, Failure> {
        guard let duration, duration != 0 else { return .success(nil) }
        guard let date = Int32(exactly: Int64(timestamp) + Int64(duration)) else { return .failure(.invalidDuration) }
        return .success(date)
    }
}

package struct MiniAppUserGesture: Equatable {
    package static let windowSeconds: TimeInterval = 10.0
    private var timestamp: TimeInterval?
    package init(timestamp: TimeInterval? = nil) { self.timestamp = timestamp }
    package mutating func record(now: TimeInterval) { timestamp = now }
    package mutating func reset() { timestamp = nil }
    package func isRecent(now: TimeInterval) -> Bool { guard let timestamp else { return false }; let e = now - timestamp; return e >= 0 && e <= Self.windowSeconds }
    package mutating func consumeIfRecent(now: TimeInterval) -> Bool { guard isRecent(now: now) else { return false }; timestamp = nil; return true }
}

struct MiniAppWireWriter {
    var bytes: [UInt8] = []
    mutating func u8(_ v: UInt8) { bytes.append(v) }
    mutating func bool(_ v: Bool) { bytes.append(v ? 1 : 0) }
    mutating func i32(_ v: Int32) { let u = UInt32(bitPattern: v); for s in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8(truncatingIfNeeded: u >> s)) } }
    mutating func u64(_ v: UInt64) { for s in stride(from: 0, to: 64, by: 8) { bytes.append(UInt8(truncatingIfNeeded: v >> s)) } }
    mutating func i64(_ v: Int64) { u64(UInt64(bitPattern: v)) }
    mutating func f64(_ v: Double) { u64(v.bitPattern) }
    mutating func str(_ s: String) { u64(UInt64(s.utf8.count)); bytes.append(contentsOf: s.utf8) }
    mutating func optStr(_ s: String?) { if let s { u8(1); str(s) } else { u8(0) } }
    mutating func optI64(_ v: Int64?) { if let v { u8(1); i64(v) } else { u8(0) } }
    mutating func strList(_ xs: [String]) { u64(UInt64(xs.count)); for x in xs { str(x) } }
    @discardableResult mutating func json(_ value: Any, depth: Int = 0) -> Bool {
        guard depth <= 512 else { return false }
        if value is NSNull { u8(0); return true }
        if let n = value as? NSNumber {
            if miniAppIsBoolNumber(n) { u8(1); bool(n.boolValue); return true }
            if let d = value as? Double, !(value is Int), !(value is Int64) { u8(3); f64(d); return true }
            if let i = value as? Int64 { u8(2); i64(i); return true }
            if let i = value as? Int { u8(2); i64(Int64(i)); return true }
            if let i = value as? Int32 { u8(2); i64(Int64(i)); return true }
            u8(3); f64(n.doubleValue); return true
        }
        if let b = value as? Bool { u8(1); bool(b); return true }
        if let s = value as? String { u8(4); str(s); return true }
        if let a = value as? [Any] { u8(5); u64(UInt64(a.count)); for e in a { if !json(e, depth: depth + 1) { return false } }; return true }
        if let d = value as? [String: Any] { u8(6); u64(UInt64(d.count)); for (k, v) in d { str(k); if !json(v, depth: depth + 1) { return false } }; return true }
        if let d = value as? Double { u8(3); f64(d); return true }
        if let i = value as? Int64 { u8(2); i64(i); return true }
        if let i = value as? Int { u8(2); i64(Int64(i)); return true }
        if let i = value as? Int32 { u8(2); i64(Int64(i)); return true }
        return false
    }
}

struct MiniAppWireReader {
    let bytes: [UInt8]; var at = 0
    mutating func u8() -> UInt8? { guard at < bytes.count else { return nil }; defer { at += 1 }; return bytes[at] }
    mutating func bool() -> Bool? { u8().flatMap { $0 == 0 ? false : ($0 == 1 ? true : nil) } }
    mutating func i32() -> Int32? {
        guard bytes.count - at >= 4 else { return nil }
        let u = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        at += 4; return Int32(bitPattern: u)
    }
    mutating func u64() -> UInt64? {
        guard bytes.count - at >= 8 else { return nil }
        let u = UInt64(bytes[at]) | UInt64(bytes[at + 1]) << 8 | UInt64(bytes[at + 2]) << 16 | UInt64(bytes[at + 3]) << 24
            | UInt64(bytes[at + 4]) << 32 | UInt64(bytes[at + 5]) << 40 | UInt64(bytes[at + 6]) << 48 | UInt64(bytes[at + 7]) << 56
        at += 8; return u
    }
    mutating func i64() -> Int64? { u64().map(Int64.init(bitPattern:)) }
    mutating func str() -> String? {
        guard let n = u64().flatMap(Int.init(exactly:)), n >= 0, n <= bytes.count - at else { return nil }
        defer { at += n }; return String(decoding: bytes[at ..< at + n], as: UTF8.self)
    }
    mutating func optStr() -> String? { guard let flag = u8() else { return nil }; return flag == 1 ? str() : nil }
    mutating func event() -> MiniAppAnswer.Event? { guard let name = str(), let data = str() else { return nil }; return (name, data) }
}

private let miniAppBoolClass: AnyClass = type(of: NSNumber(value: true))
private let miniAppNumClass: AnyClass = type(of: NSNumber(value: 1))
func miniAppIsBoolNumber(_ n: NSNumber) -> Bool {
    if miniAppBoolClass !== miniAppNumClass { return type(of: n) === miniAppBoolClass }
    let d = n.doubleValue
    guard d == 0 || d == 1, let data = try? JSONSerialization.data(withJSONObject: [n]), data.count >= 2 else { return false }
    return data[1] == 0x74 || data[1] == 0x66
}

func miniAppCall(_ op: UInt8, payload: MiniAppPayload? = nil, _ encode: (inout MiniAppWireWriter) -> Void = { _ in }) -> MiniAppWireReader? {
    var w = MiniAppWireWriter(); w.u8(op); encode(&w)
    return telegram_mini_app_call(payload?.handle ?? 0, w.bytes, w.bytes.count).bytes.map { MiniAppWireReader(bytes: $0) }
}

package final class MiniAppPayload {
    let handle: UInt64
    private init(handle: UInt64) { self.handle = handle }
    deinit { _ = loom_bridge_free(handle) }

    package convenience init?(rawJSON: String?) {
        guard let rawJSON, rawJSON.utf8.count <= MiniAppBridgeRules.maxEventDataBytes else { return nil }
        let bytes = Array(rawJSON.utf8)
        guard let id = telegram_mini_app_parse(0, bytes, bytes.count).object else { return nil }
        self.init(handle: id)
    }

    package convenience init?(dictionary: [String: Any]?) {
        guard let dictionary else { return nil }
        var w = MiniAppWireWriter()
        guard w.json(dictionary), let id = telegram_mini_app_parse(1, w.bytes, w.bytes.count).object else { return nil }
        self.init(handle: id)
    }

    package func string(_ key: String) -> String? {
        var r = miniAppCall(0, payload: self) { $0.str(key) }; return r?.optStr()
    }

    package func bool(_ key: String) -> Bool? {
        guard var r = miniAppCall(1, payload: self, { $0.str(key) }), r.u8() == 1 else { return nil }
        return r.bool()
    }
}

package enum MiniAppBridgeRules {
    package static let maxEventDataBytes = 32 * 1024 * 1024
    package static let maxSendDataBytes = 4096, maxBiometryTokenBytes = 1024
    package static let maxPopupTitleLength = 64, maxPopupMessageLength = 256, maxPopupButtonTextLength = 64, maxPopupButtonIdLength = 64, maxPopupButtons = 3

    package static func isVerifyAgeBot(botUsername: String?, configuredUsername: String) -> Bool {
        var r = miniAppCall(2) { $0.optStr(botUsername); $0.str(configuredUsername) }; return r?.bool() ?? false
    }

    package static func verifyAge(parsed payload: MiniAppPayload?, minimumAge: Int32, isVerifyAgeBot: Bool) -> Bool? {
        guard var r = miniAppCall(3, payload: payload, { $0.i32(minimumAge); $0.bool(isVerifyAgeBot) }), r.u8() == 1 else { return nil }
        return r.bool()
    }
    package static func verifyAge(payload: [String: Any]?, minimumAge: Int32, isVerifyAgeBot: Bool) -> Bool? {
        verifyAge(parsed: MiniAppPayload(dictionary: payload), minimumAge: minimumAge, isVerifyAgeBot: isVerifyAgeBot)
    }

    package static func telegramLink(pathFull: String, meUrlPrefix: String) -> String? {
        var r = miniAppCall(4) { $0.str(pathFull); $0.str(meUrlPrefix) }; return r?.optStr()
    }

    package static func openLink(parsed payload: MiniAppPayload?) -> MiniAppOpenLink? {
        guard var r = miniAppCall(5, payload: payload), r.u8() == 1, let url = r.str(), let scheme = r.str(), let iv = r.bool() else { return nil }
        return MiniAppOpenLink(url: url, scheme: scheme, tryInstantView: iv)
    }
    package static func openLink(payload: [String: Any]?) -> MiniAppOpenLink? { openLink(parsed: MiniAppPayload(dictionary: payload)) }

    package static func sanitizeDownloadFileName(_ raw: String) -> String? {
        var r = miniAppCall(6) { $0.str(raw) }; return r?.optStr()
    }

    package static func downloadKind(fileName: String) -> MiniAppDownloadKind {
        var r = miniAppCall(7) { $0.str(fileName) }; return MiniAppDownloadKind(wire: r?.u8() ?? 2)
    }

    package static func downloadRequest(parsed payload: MiniAppPayload?) -> MiniAppDownloadDecision {
        guard var r = miniAppCall(8, payload: payload), let tag = r.u8() else { return .ignore }
        if tag == 1 { return .reject }
        guard tag == 2, let url = r.str(), let name = r.str(), let kind = r.u8() else { return .ignore }
        return .download(url: url, fileName: name, kind: MiniAppDownloadKind(wire: kind))
    }
    package static func downloadRequest(payload: [String: Any]?) -> MiniAppDownloadDecision { downloadRequest(parsed: MiniAppPayload(dictionary: payload)) }

    package static func shareToStory(parsed payload: MiniAppPayload?) -> MiniAppShareToStory? {
        guard var r = miniAppCall(9, payload: payload), r.u8() == 1, let url = r.str() else { return nil }
        return MiniAppShareToStory(mediaUrl: url, text: r.optStr())
    }
    package static func shareToStory(payload: [String: Any]?) -> MiniAppShareToStory? { shareToStory(parsed: MiniAppPayload(dictionary: payload)) }

    package static func switchInlineQuery(parsed payload: MiniAppPayload?, botUsername: String?) -> MiniAppSwitchInline? {
        guard var r = miniAppCall(10, payload: payload, { $0.optStr(botUsername) }), r.u8() == 1, let text = r.str(), let n = r.u64().flatMap(Int.init(exactly:)) else { return nil }
        var types: [String] = []; types.reserveCapacity(n)
        for _ in 0 ..< n { guard let t = r.str() else { return nil }; types.append(t) }
        return MiniAppSwitchInline(inputText: text, chatTypes: types)
    }
    package static func switchInlineQuery(payload: [String: Any]?, botUsername: String?) -> MiniAppSwitchInline? {
        switchInlineQuery(parsed: MiniAppPayload(dictionary: payload), botUsername: botUsername)
    }

    package static func sendData(rawData: String?, isSimple: Bool) -> String? {
        if let rawData, rawData.utf8.count > maxEventDataBytes { return nil }
        var r = miniAppCall(11) { $0.optStr(rawData); $0.bool(isSimple) }; return r?.optStr()
    }
    package static func sendData(parsed payload: MiniAppPayload?, isSimple: Bool) -> String? {
        var r = miniAppCall(12, payload: payload) { $0.bool(isSimple) }; return r?.optStr()
    }

    package static func customMethod(parsed payload: MiniAppPayload?) -> MiniAppCustomMethod? {
        guard var r = miniAppCall(13, payload: payload), r.u8() == 1, let id = r.str(), let method = r.str(), let params = r.str() else { return nil }
        return MiniAppCustomMethod(requestId: id, method: method, params: params)
    }
    package static func customMethod(payload: [String: Any]?) -> MiniAppCustomMethod? { customMethod(parsed: MiniAppPayload(dictionary: payload)) }

    package static func isWhitelistedBot(rawBotId: Int64?, configuredValues: [Any]?) -> Bool {
        guard let rawBotId, let configuredValues else { return false }
        var w = MiniAppWireWriter(); w.u8(14); w.i64(rawBotId)
        guard w.json(configuredValues), let bytes = telegram_mini_app_call(0, w.bytes, w.bytes.count).bytes else { return false }
        var r = MiniAppWireReader(bytes: bytes); return r.bool() ?? false
    }

    package static func popup(parsed payload: MiniAppPayload?, defaultTitle: String) -> MiniAppPopup? {
        guard var r = miniAppCall(15, payload: payload, { $0.str(defaultTitle) }), r.u8() == 1, let title = r.str(), let message = r.str(), let n = r.u64().flatMap(Int.init(exactly:)) else { return nil }
        var buttons: [MiniAppPopupButton] = []; buttons.reserveCapacity(n)
        for _ in 0 ..< n {
            guard let id = r.str(), let k = r.u8().flatMap(MiniAppPopupButton.Kind.init(wire:)) else { return nil }
            buttons.append(MiniAppPopupButton(id: id, kind: k, title: r.optStr()))
        }
        return MiniAppPopup(title: title, message: message, buttons: buttons)
    }
    package static func popup(payload: [String: Any]?, defaultTitle: String) -> MiniAppPopup? { popup(parsed: MiniAppPayload(dictionary: payload), defaultTitle: defaultTitle) }

    package static func biometryTokenUpdate(parsed payload: MiniAppPayload?) -> MiniAppBiometryTokenDecision {
        guard var r = miniAppCall(16, payload: payload), let tag = r.u8() else { return .ignore }
        if tag == 1 { return .invalid }
        guard tag == 2, let token = r.str() else { return .ignore }
        return .update(token: token)
    }
    package static func biometryTokenUpdate(payload: [String: Any]?) -> MiniAppBiometryTokenDecision { biometryTokenUpdate(parsed: MiniAppPayload(dictionary: payload)) }

    package static func storageRequest(kind: MiniAppStorageKind, operation: MiniAppStorageOperation, parsed payload: MiniAppPayload?, hasBot: Bool) -> MiniAppStorageDecision {
        guard var r = miniAppCall(17, payload: payload, { $0.u8(operation.wire); $0.bool(hasBot) }), let tag = r.u8() else { return .ignore }
        switch tag {
        case 1: guard let id = r.str(), let err = r.u8().flatMap(MiniAppStorageFailure.init(wire:)) else { return .ignore }; return .fail(requestId: id, error: err)
        case 2: guard let id = r.str(), let key = r.str() else { return .ignore }; return .save(requestId: id, key: key, value: r.optStr())
        case 3: guard let id = r.str(), let key = r.str() else { return .ignore }; return .get(requestId: id, key: key)
        case 4: guard let id = r.str() else { return .ignore }; return .clear(requestId: id)
        case 5: guard let id = r.str(), let key = r.str() else { return .ignore }; return .restore(requestId: id, key: key)
        default: return .ignore
        }
    }
    package static func storageRequest(kind: MiniAppStorageKind, operation: MiniAppStorageOperation, payload: [String: Any]?, hasBot: Bool) -> MiniAppStorageDecision {
        storageRequest(kind: kind, operation: operation, parsed: MiniAppPayload(dictionary: payload), hasBot: hasBot)
    }

    package static func parseEmojiStatus(parsed payload: MiniAppPayload?, timestamp: Int32) -> Result<MiniAppEmojiStatusParameters, MiniAppEmojiStatusParameters.Failure> {
        guard var r = miniAppCall(18, payload: payload, { $0.i32(timestamp) }), let ok = r.u8() else { return .failure(.invalidEmoji) }
        if ok == 1, let id = r.i64(), let hasDur = r.u8() {
            return .success(MiniAppEmojiStatusParameters(fileId: id, duration: hasDur == 1 ? r.i32() : nil))
        }
        return .failure(r.u8() == 1 ? .invalidDuration : .invalidEmoji)
    }
    package static func parseEmojiStatus(_ data: [String: Any]?, timestamp: Int32) -> Result<MiniAppEmojiStatusParameters, MiniAppEmojiStatusParameters.Failure> {
        parseEmojiStatus(parsed: MiniAppPayload(dictionary: data), timestamp: timestamp)
    }

    package static func strictBool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let n = value as? NSNumber { return miniAppIsBoolNumber(n) ? n.boolValue : nil }
        return value as? Bool
    }
}
