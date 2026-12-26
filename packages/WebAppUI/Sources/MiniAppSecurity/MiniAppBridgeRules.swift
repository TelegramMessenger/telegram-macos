import Foundation
import PlatformServices

package enum MiniAppStorageKind: String, Equatable {
    case device, secure
    package func event(_ suffix: String) -> String { "\(rawValue)_storage_\(suffix)" }
}

package enum MiniAppStorageOperation: Equatable { case save, get, clear, restore }

package enum MiniAppStorageFailure: String, Error, Equatable {
    case unknown = "UNKNOWN_ERROR", quota = "QUOTA_EXCEEDED", key = "KEY_INVALID", value = "VALUE_INVALID"
    case storageNotEmpty = "STORAGE_NOT_EMPTY", restoreUnavailable = "RESTORE_UNAVAILABLE", restoreCancelled = "RESTORE_CANCELLED"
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
    package var savedNoticeKind: String {
        switch self { case .photo: return "webPhoto"; case .video: return "webVideo"; case .file: return "file" }
    }
}

package enum MiniAppDownloadDecision: Equatable {
    case ignore, reject, download(url: String, fileName: String, kind: MiniAppDownloadKind)
}

package struct MiniAppOpenLink: Equatable { package let url: String, scheme: String; package let tryInstantView: Bool }
package struct MiniAppShareToStory: Equatable { package let mediaUrl: String; package let text: String? }
package struct MiniAppSwitchInline: Equatable { package let inputText: String; package let chatTypes: [String] }
package struct MiniAppCustomMethod: Equatable { package let requestId: String, method: String, params: String }
package enum MiniAppBiometryTokenDecision: Equatable { case ignore, invalid, update(token: String) }

package struct MiniAppPopupButton: Equatable {
    package enum Kind: String, Equatable { case `default`, destructive, ok, close, cancel }
    package let id: String; package let kind: Kind; package let title: String?
}

package struct MiniAppPopup: Equatable {
    package let title: String, message: String; package let buttons: [MiniAppPopupButton]
}

package struct MiniAppEmojiStatusParameters: Equatable {
    package enum Failure: String, Error, Equatable {
        case invalidEmoji = "SUGGESTED_EMOJI_INVALID", invalidDuration = "DURATION_INVALID"
        case userDeclined = "USER_DECLINED", serverError = "SERVER_ERROR", unknownError = "UNKNOWN_ERROR"
    }

    package let fileId: Int64
    package let duration: Int32?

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

    package func isRecent(now: TimeInterval) -> Bool {
        guard let timestamp else { return false }
        let elapsed = now - timestamp
        return elapsed >= 0 && elapsed <= Self.windowSeconds
    }

    package mutating func consumeIfRecent(now: TimeInterval) -> Bool {
        guard isRecent(now: now) else { return false }
        timestamp = nil
        return true
    }
}

package enum MiniAppBridgeRules {
    package static let maxSendDataBytes = 4096, maxBiometryTokenBytes = 1024
    package static let maxPopupTitleLength = 64, maxPopupMessageLength = 256, maxPopupButtonTextLength = 64, maxPopupButtonIdLength = 64, maxPopupButtons = 3

    private static let blockedOpenLinkSchemes: Set<String> = ["javascript", "data", "file", "vbscript", "blob", "about"]
    private static let allowedInlineChatTypes: Set<String> = ["users", "bots", "groups", "channels"]
    private static let photoExtensions = [".jpg", ".jpeg", ".png", ".gif", ".tiff", ".tif", ".webp", ".heic", ".heif"]
    private static let videoExtensions = [".mp4", ".mov", ".m4v", ".webm", ".mkv"]

    package static func isVerifyAgeBot(botUsername: String?, configuredUsername: String) -> Bool {
        guard let bot = botUsername?.trimmingCharacters(in: .whitespacesAndNewlines), !bot.isEmpty else { return false }
        let configured = configuredUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        return !configured.isEmpty && bot.lowercased() == configured.lowercased()
    }

    package static func verifyAge(payload: [String: Any]?, minimumAge: Int32, isVerifyAgeBot: Bool) -> Bool? {
        guard isVerifyAgeBot, let payload,
              let passed = strictBool(payload["passed"]),
              let age = finiteNonBooleanDouble(payload["age"]) else { return nil }
        return passed && age >= Double(minimumAge)
    }

    package static func telegramLink(pathFull: String, meUrlPrefix: String) -> String? {
        guard pathFull.hasPrefix("/"), !pathFull.hasPrefix("//"),
              !pathFull.contains("#"), !pathFull.contains("\\"),
              pathFull.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !pathFull.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return nil }
        let base = meUrlPrefix.hasSuffix("/") ? String(meUrlPrefix.dropLast()) : meUrlPrefix
        guard let baseURL = URL(string: base),
              let baseScheme = baseURL.scheme?.lowercased(), baseScheme == "https" || baseScheme == "http",
              let baseHost = baseURL.host?.lowercased(), !baseHost.isEmpty,
              let url = URL(string: base + pathFull),
              url.scheme?.lowercased() == baseScheme, url.host?.lowercased() == baseHost,
              url.port == baseURL.port, url.user == nil, url.password == nil, url.fragment == nil else { return nil }
        return url.absoluteString
    }

    package static func openLink(payload: [String: Any]?) -> MiniAppOpenLink? {
        guard let payload, let rawURL = payload["url"] as? String,
              !rawURL.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return nil }
        let trimmed = rawURL.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parsed = URL(string: trimmed)
            ?? trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
        guard let parsed, let scheme = parsed.scheme?.lowercased(), !scheme.isEmpty,
              !blockedOpenLinkSchemes.contains(scheme) else { return nil }
        return MiniAppOpenLink(url: trimmed, scheme: scheme, tryInstantView: strictBool(payload["try_instant_view"]) ?? false)
    }

    package static func sanitizeDownloadFileName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..",
              !trimmed.contains("/"), !trimmed.contains("\\"),
              !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return nil }
        return PlatformDownloadName(trimmed, fallbackExtension: nil)?.fileName
    }

    package static func downloadKind(fileName: String) -> MiniAppDownloadKind {
        let lower = fileName.lowercased()
        if photoExtensions.contains(where: lower.hasSuffix) { return .photo }
        if videoExtensions.contains(where: lower.hasSuffix) { return .video }
        return .file
    }

    package static func downloadRequest(payload: [String: Any]?) -> MiniAppDownloadDecision {
        guard let payload, let url = payload["url"] as? String, let rawName = payload["file_name"] as? String else { return .ignore }
        guard MiniAppMediaURLPolicy.isAllowed(url), let fileName = sanitizeDownloadFileName(rawName) else { return .reject }
        return .download(url: url, fileName: fileName, kind: downloadKind(fileName: fileName))
    }

    package static func shareToStory(payload: [String: Any]?) -> MiniAppShareToStory? {
        guard let payload, let mediaUrl = payload["media_url"] as? String, MiniAppMediaURLPolicy.isAllowed(mediaUrl) else { return nil }
        return MiniAppShareToStory(mediaUrl: mediaUrl, text: payload["text"] as? String)
    }

    package static func switchInlineQuery(payload: [String: Any]?, botUsername: String?) -> MiniAppSwitchInline? {
        guard let payload, let query = payload["query"] as? String,
              let username = botUsername?.trimmingCharacters(in: .whitespacesAndNewlines), !username.isEmpty else { return nil }
        var filtered: [String] = []
        if let rawTypes = payload["chat_types"] {
            guard let array = rawTypes as? [String] else { return nil }
            if !array.isEmpty {
                var seen: Set<String> = []
                for entry in array where allowedInlineChatTypes.contains(entry) && seen.insert(entry).inserted { filtered.append(entry) }
                guard !filtered.isEmpty else { return nil }
            }
        }
        return MiniAppSwitchInline(inputText: "@\(username) " + query, chatTypes: filtered)
    }

    package static func sendData(rawData: String?, isSimple: Bool) -> String? {
        guard isSimple, let rawData, let data = rawData.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              let payload = json["data"] else { return nil }
        let encoded = (payload as? String)
            ?? (JSONSerialization.isValidJSONObject(payload) ? (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } : nil)
        guard let encoded, !encoded.isEmpty, encoded.utf8.count <= maxSendDataBytes else { return nil }
        return encoded
    }

    package static func customMethod(payload: [String: Any]?) -> MiniAppCustomMethod? {
        guard let payload, let requestId = payload["req_id"] as? String,
              let method = payload["method"] as? String, !method.isEmpty,
              let rawParams = payload["params"] else { return nil }
        let params = (rawParams as? String)
            ?? (JSONSerialization.isValidJSONObject(rawParams) ? (try? JSONSerialization.data(withJSONObject: rawParams, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } : nil)
            ?? encodeJSONFragment(rawParams)
            ?? "{}"
        return MiniAppCustomMethod(requestId: requestId, method: method, params: params)
    }

    package static func isWhitelistedBot(rawBotId: Int64?, configuredValues: [Any]?) -> Bool {
        guard let rawBotId, let configuredValues else { return false }
        return configuredValues.contains { exactInt64($0) == rawBotId }
    }

    package static func popup(payload: [String: Any]?, defaultTitle: String) -> MiniAppPopup? {
        guard let payload, let rawMessage = payload["message"] as? String else { return nil }
        let message = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, message.count <= maxPopupMessageLength else { return nil }
        var title = defaultTitle
        if let rawTitle = payload["title"], !(rawTitle is NSNull) {
            guard let stringTitle = rawTitle as? String else { return nil }
            let trimmed = stringTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count <= maxPopupTitleLength else { return nil }
            if !trimmed.isEmpty { title = trimmed }
        }
        guard let rawButtons = payload["buttons"] else {
            return MiniAppPopup(title: title, message: message, buttons: [MiniAppPopupButton(id: "", kind: .close, title: nil)])
        }
        guard let list = rawButtons as? [[String: Any]], !list.isEmpty else { return nil }
        var buttons: [MiniAppPopupButton] = []
        for entry in list {
            var id = ""
            if let rawId = entry["id"], !(rawId is NSNull) {
                guard let stringId = rawId as? String, stringId.count <= maxPopupButtonIdLength else { continue }
                id = stringId
            }
            let kindName: String
            if let rawType = entry["type"], !(rawType is NSNull) {
                guard let stringType = rawType as? String else { continue }
                kindName = stringType
            } else { kindName = "default" }
            guard let kind = MiniAppPopupButton.Kind(rawValue: kindName) else { continue }
            var buttonTitle: String?
            if kind == .default || kind == .destructive {
                guard let rawText = entry["text"] as? String else { continue }
                let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, text.count <= maxPopupButtonTextLength else { continue }
                buttonTitle = text
            }
            buttons.append(MiniAppPopupButton(id: id, kind: kind, title: buttonTitle))
            if buttons.count == maxPopupButtons { break }
        }
        guard !buttons.isEmpty else { return nil }
        return MiniAppPopup(title: title, message: message, buttons: buttons)
    }

    package static func biometryTokenUpdate(payload: [String: Any]?) -> MiniAppBiometryTokenDecision {
        guard let payload, let token = payload["token"] as? String else { return .ignore }
        return token.utf8.count > maxBiometryTokenBytes ? .invalid : .update(token: token)
    }

    package static func storageRequest(kind: MiniAppStorageKind, operation: MiniAppStorageOperation, payload: [String: Any]?, hasBot: Bool) -> MiniAppStorageDecision {
        guard let payload, let requestId = payload["req_id"] as? String else { return .ignore }
        guard hasBot else { return .fail(requestId: requestId, error: .unknown) }
        if operation == .clear { return .clear(requestId: requestId) }
        guard let key = payload["key"] as? String else { return .fail(requestId: requestId, error: .key) }
        switch operation {
        case .get: return .get(requestId: requestId, key: key)
        case .restore: return .restore(requestId: requestId, key: key)
        case .clear: return .clear(requestId: requestId)
        case .save:
            switch payload["value"] {
            case let string as String: return .save(requestId: requestId, key: key, value: string)
            case is NSNull: return .save(requestId: requestId, key: key, value: nil)
            default: return .fail(requestId: requestId, error: .value)
            }
        }
    }

    package static func parseEmojiStatus(_ data: [String: Any]?, timestamp: Int32) -> Result<MiniAppEmojiStatusParameters, MiniAppEmojiStatusParameters.Failure> {
        guard let text = data?["custom_emoji_id"] as? String, let fileId = Int64(text), fileId != 0 else { return .failure(.invalidEmoji) }
        var duration: Int32?
        if let value = data?["duration"], !(value is NSNull) {
            let integer = (value as? String).flatMap(Int64.init) ?? exactInt64(value)
            guard let integer, integer >= 0, let seconds = Int32(exactly: integer) else { return .failure(.invalidDuration) }
            duration = seconds == 0 ? nil : seconds
        }
        let parameters = MiniAppEmojiStatusParameters(fileId: fileId, duration: duration)
        return parameters.expirationDate(timestamp: timestamp).map { _ in parameters }
    }

    private static func encodeJSONFragment(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject([value]),
              let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              let wrapped = String(data: data, encoding: .utf8), wrapped.count >= 2 else { return nil }
        return String(wrapped.dropFirst().dropLast())
    }

    private static func isBooleanNSNumber(_ number: NSNumber) -> Bool {
        let doubleValue = number.doubleValue
        guard doubleValue == 0 || doubleValue == 1,
              let data = try? JSONSerialization.data(withJSONObject: [number], options: []),
              data.count >= 2 else { return false }
        return data[1] == UInt8(ascii: "t") || data[1] == UInt8(ascii: "f")
    }

    package static func strictBool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let number = value as? NSNumber { return isBooleanNSNumber(number) ? number.boolValue : nil }
        return value as? Bool
    }

    private static func finiteNonBooleanDouble(_ value: Any?) -> Double? {
        guard let value else { return nil }
        if let number = value as? NSNumber { return !isBooleanNSNumber(number) && number.doubleValue.isFinite ? number.doubleValue : nil }
        if let d = value as? Double { return d.isFinite ? d : nil }
        if let i = value as? Int { return Double(i) }
        return nil
    }

    private static func exactInt64(_ value: Any) -> Int64? {
        if let number = value as? NSNumber { return !isBooleanNSNumber(number) && number.doubleValue.isFinite ? Int64(exactly: number.doubleValue) : nil }
        if let i64 = value as? Int64 { return i64 }
        if let i = value as? Int { return Int64(i) }
        if let d = value as? Double, d.isFinite { return Int64(exactly: d) }
        return nil
    }
}
