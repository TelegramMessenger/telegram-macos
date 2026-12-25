import Foundation
import PlatformServices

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
        func busText(_ value: String) -> String {
            String(String.UnicodeScalarView(value.unicodeScalars.map { $0.value == 0 ? "\u{FFFD}" : $0 }))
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
                let isFile = sound.unicodeScalars.first == "/" && !sound.utf8.contains(0)
                hints[isFile ? "sound-file" : "sound-name"] = .string(isFile ? sound : Self.soundName)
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
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result.append("&amp;")
            case "<": result.append("&lt;")
            case ">": result.append("&gt;")
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
