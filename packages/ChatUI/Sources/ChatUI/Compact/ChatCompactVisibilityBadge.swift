import Foundation
import ChatCore
import LoomCore
import TelegramCore
import TelegramUtils

enum ChatCompactVisibilityBadge {
    private static let document = ChatPresentationDocument("chat.history.visibility", bundle: .module)

    static func title(_ source: EngineMessage, incoming: Bool, welcomeEditor: Bool = false) -> String? {
        let message = source._asMessage()
        let replacement = message.activeEphemeralReplacementMessage != nil
        let privateMessage = ChatMessageEligibility.hasPrivateNamespace(source.id)
        guard replacement || privateMessage else { return nil }
        let recipient = message.ephemeralOutgoingAttribute.flatMap { source.peers[$0.botPeerId] }
        let facts: Value = [
            "incoming": .bool(incoming), "replacement": .bool(replacement), "privateMessage": .bool(privateMessage), "welcomeEditor": .bool(welcomeEditor),
            "handle": recipient?.addressName.map(Value.string) ?? .null, "name": recipient.map { .string($0.compactDisplayTitle) } ?? .null
        ]
        return document.value("title", [facts], slot: "result")?.asString
    }

    struct Layout {
        let size: CGSize
        private let badge: LoomRecord

        init(title: String, incoming: Bool, maxWidth: CGFloat) {
            let facts: Value = ["title": .string(title), "incoming": .bool(incoming), "width": .double(maxWidth), "m": ChatHistoryMetrics.current.status]
            if case let .record(result)? = document.value("layout", [facts], slot: "result") {
                badge = result
                size = CGSize(width: result["width"]?.asFiniteDouble ?? 0, height: result["height"]?.asFiniteDouble ?? 0)
            } else {
                badge = LoomRecord()
                size = .zero
            }
        }

        func add(frame: CGRect, to chrome: inout ChatLoomDrawnRowChrome) {
            var data = badge
            data["x"] = .double(frame.minX)
            data["y"] = .double(frame.minY)
            chrome.visibility = data
            chrome.regions.append((.guestBadge, CGRect(origin: frame.origin, size: CGSize(width: frame.width, height: badge["h"]?.asFiniteDouble ?? 0))))
        }
    }
}
