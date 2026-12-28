import Foundation
import PlatformServices
import TelegramRust

public struct DesktopNotificationCapabilities: Equatable {
    public let actions, body, bodyMarkup, inhibitions, inlineReply, sound: Bool

    public init(_ names: [String]) {
        actions = names.contains("actions")
        body = names.contains("body")
        bodyMarkup = names.contains("body-markup")
        inhibitions = names.contains("inhibitions")
        inlineReply = names.contains("inline-reply")
        sound = names.contains("sound")
    }
}

public enum DesktopNotificationAction: String {
    case open = "default"
    case dismiss = "dismiss"
    case reply = "inline-reply"
}

public struct DesktopNotificationCall: Equatable {
    public enum Hint: Equatable {
        case string(String)
        case flag(Bool)
    }

    static let soundName = "message-new-instant"

    public let summary: String
    public let body: String
    public let actions: [String]
    public internal(set) var hints: [String: Hint]

    public init(_ request: PlatformNotificationRequest, reply: PlatformNotificationReplyAction?, capabilities: DesktopNotificationCapabilities) {
        let can = [capabilities.actions, capabilities.body, capabilities.bodyMarkup, capabilities.inlineReply, capabilities.sound]
        let flags = can.indices.reduce(UInt64(0)) { can[$1] ? $0 | 1 << UInt64($1) : $0 }
        let values = [request.title, request.subtitle, request.body, request.soundName, request.dismissButtonTitle,
                      reply?.title, reply?.placeholder, reply?.buttonTitle]
        var summary = request.title, body = ""
        var actions: [String] = []
        var hints: [String: Hint] = [:]
        for line in Self.lines(values, { telegram_notification_call(flags, $0, $0.count) }) {
            switch line[0] {
            case "text": (summary, body) = (line[1], line[2])
            case "action": actions += line[1...]
            case "flag": hints[line[1]] = .flag(line[2] == "1")
            default: hints[line[1]] = .string(line[2])
            }
        }
        (self.summary, self.body, self.actions, self.hints) = (summary, body, actions, hints)
    }

    public func offers(_ action: DesktopNotificationAction) -> Bool {
        stride(from: 0, to: actions.count, by: 2).contains { actions[$0] == action.rawValue }
    }

    static func lines(_ values: [String?], _ ask: ([UInt8]) -> TelegramRustAnswer) -> [[String]] {
        let input = values.reduce(into: [UInt8]()) { $0 += $1.map { Array($0.utf8) + [0xFF] } ?? [0xFE, 0xFF] }
        return (ask(input).bytes ?? []).split(separator: 0xFE).map { line in
            line.split(separator: 0xFF, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        }
    }
}

extension TelegramRustAnswer {
    var lines: [[String]] {
        (bytes ?? []).split(separator: 0xFE).map { line in
            line.split(separator: 0xFF, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        }
    }
}
