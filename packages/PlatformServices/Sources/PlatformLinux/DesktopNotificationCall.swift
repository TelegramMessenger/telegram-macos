import Foundation
import PlatformServices

public struct DesktopNotificationCapabilities: Equatable {
    public let actions: Bool
    public let body: Bool
    public let bodyMarkup: Bool
    public let inlineReply: Bool
    public let sound: Bool

    public init(_ names: [String]) {
        actions = names.contains("actions")
        body = names.contains("body")
        bodyMarkup = names.contains("body-markup")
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

    public let summary: String
    public let body: String
    public let actions: [String]
    public internal(set) var hints: [String: Hint]

    public init(_ request: PlatformNotificationRequest, reply: PlatformNotificationReplyAction?, capabilities: DesktopNotificationCapabilities) {
        func busText(_ value: String) -> String {
            value.replacingOccurrences(of: "\0", with: "\u{FFFD}")
        }
        var actions: [String] = []
        var hints: [String: Hint] = ["category": .string("im.received")]
        if capabilities.actions {
            actions += [DesktopNotificationAction.open.rawValue, ""]
            if let title = request.dismissButtonTitle {
                actions += [DesktopNotificationAction.dismiss.rawValue, busText(title)]
            }
            if let reply = reply, capabilities.inlineReply {
                actions += [DesktopNotificationAction.reply.rawValue, busText(reply.title)]
                hints["x-kde-reply-placeholder-text"] = .string(busText(reply.placeholder))
                hints["x-kde-reply-submit-button-text"] = .string(busText(reply.buttonTitle))
            }
        }
        if capabilities.sound {
            if let sound = request.soundName {
                let isFile = sound.hasPrefix("/") && !sound.contains("\0")
                hints[isFile ? "sound-file" : "sound-name"] = .string(isFile ? sound : "message-new-instant")
            } else {
                hints["suppress-sound"] = .flag(true)
            }
        }
        let text = busText([request.subtitle ?? "", request.body].filter { !$0.isEmpty }.joined(separator: "\n"))
        summary = busText(request.title)
        body = !capabilities.body ? "" : (capabilities.bodyMarkup ? Self.escaped(text) : text)
        self.actions = actions
        self.hints = hints
    }

    public func offers(_ action: DesktopNotificationAction) -> Bool {
        stride(from: 0, to: actions.count, by: 2).contains { actions[$0] == action.rawValue }
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
