import Foundation; import LoomApp; import LoomUI
import TelegramCore

public struct ChatAssistantCard: Equatable {
    public enum Kind: String {
        case status
        case loop
        case plan
        case confirm
        case transcript
    }

    public enum Clock: Equatable {
        case countdown(to: Int32)
        case elapsed(from: Int32, until: Int32?)

        public var isRunning: Bool {
            switch self {
            case .countdown, .elapsed(_, nil): return true
            case .elapsed: return false
            }
        }
    }

    public struct Button: Equatable {
        public let title: String
        public let request: String

        public init(_ title: String, request: String) {
            self.title = title
            self.request = request
        }
    }

    public let kind: Kind
    public let badge: String
    public let title: String
    public let subtitle: String
    public let body: String
    public let steps: [String]
    public let footer: String
    public let buttons: [Button]
    public let clock: Clock?

    public init(_ kind: Kind, badge: String, title: String, subtitle: String = "", body: String = "", steps: [String] = [], footer: String = "", buttons: [Button] = [], clock: Clock? = nil) {
        self.kind = kind
        self.badge = badge
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.steps = steps
        self.footer = footer
        self.buttons = buttons
        self.clock = clock
    }
}

public final class ChatAssistantWidgetAttribute: EngineMessage.Attribute {
    public enum Content {
        case card(ChatAssistantCard)
        case html(LoomPixelImage, CGSize)
    }

    public let content: Content?

    public init(_ content: Content) {
        self.content = content
    }

    public init(decoder: EnginePostboxDecoder) {
        content = nil
    }

    public func encode(_ encoder: EnginePostboxEncoder) {}
}

public protocol ChatEmbeddedCard: AnyObject {
    var revision: Int { get }
    func estimatedHeight(for width: CGFloat) -> CGFloat
    func measure(width: CGFloat) -> CGFloat
    func view(width: CGFloat) -> (any LoomPageView)?
}

public final class ChatEmbeddedCardAttribute: EngineMessage.Attribute {
    public let card: ChatEmbeddedCard?

    public init(_ card: ChatEmbeddedCard) {
        self.card = card
    }

    public init(decoder: EnginePostboxDecoder) {
        card = nil
    }

    public func encode(_ encoder: EnginePostboxEncoder) {}
}
