import Foundation
import ChatCore
import ChatDrawnRows
import LoomCore
import Postbox
import TelegramCore
import TelegramUtils

public enum ChatCompactVisibilityBadge {
    public static func hasPrivateNamespace(_ message: Message) -> Bool {
        Namespaces.Message.allEphemeral.contains(message.id.namespace) || Namespaces.Message.allWelcomeMessages.contains(message.id.namespace)
    }

    public static func allowsReply(_ message: Message, accountPeerId: PeerId) -> Bool {
        guard message.activeEphemeralReplacementMessage == nil else { return false }
        if Namespaces.Message.allEphemeral.contains(message.id.namespace) {
            return message.flags.contains(.Incoming) && ephemeralReplyBotPeerId(message, accountPeerId: accountPeerId) != nil
        }
        return true
    }

    private static let document = ChatPresentationDocument("chat.history.visibility", bundle: .module)

    public static func title(_ message: Message, incoming: Bool) -> String? {
        let replacement = message.activeEphemeralReplacementMessage != nil
        let privateMessage = hasPrivateNamespace(message)
        guard replacement || privateMessage else { return nil }
        let recipient = message.ephemeralOutgoingAttribute.flatMap { message.peers[$0.botPeerId] }
        let facts: Value = [
            "incoming": .bool(incoming), "replacement": .bool(replacement), "privateMessage": .bool(privateMessage),
            "handle": recipient?.addressName.map(Value.string) ?? .null, "name": recipient.map { .string($0.compactDisplayTitle) } ?? .null
        ]
        return document.value("title", [facts], slot: "result")?.asString
    }

    public struct Layout {
        public let size: CGSize
        private let badge: LoomRecord

        public init(title: String, incoming: Bool, maxWidth: CGFloat) {
            let facts: Value = ["title": .string(title), "incoming": .bool(incoming), "width": .double(maxWidth), "m": ChatHistoryMetrics.current.status]
            if case let .record(result)? = document.value("layout", [facts], slot: "result") {
                badge = result
                size = CGSize(width: result["width"]?.asFiniteDouble ?? 0, height: result["height"]?.asFiniteDouble ?? 0)
            } else {
                badge = LoomRecord()
                size = .zero
            }
        }

        public func add(frame: CGRect, to chrome: inout ChatLoomDrawnRowChrome) {
            var data = badge
            data["x"] = .double(frame.minX)
            data["y"] = .double(frame.minY)
            chrome.visibility = data
            chrome.regions.append((.guestBadge, CGRect(origin: frame.origin, size: CGSize(width: frame.width, height: badge["h"]?.asFiniteDouble ?? 0))))
        }
    }
}
