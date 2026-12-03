import Cocoa
import LoomUI
import Postbox

public struct AIFloatingWindowTarget {
    public let key: String
    public let peer: Peer?
    public let title: String
    public let place: String
    public let rect: NSRect
    public let view: NSView
    public let cornerRadius: CGFloat
    public let conversationKey: String?
    public let contextTarget: AssistantDropTarget?
    public let attach: (AIAssistantChatContents) -> Void

    public init(
        key: String,
        peer: Peer?,
        title: String,
        place: String,
        rect: NSRect,
        view: NSView,
        cornerRadius: CGFloat,
        conversationKey: String? = nil,
        contextTarget: AssistantDropTarget? = nil,
        attach: @escaping (AIAssistantChatContents) -> Void
    ) {
        self.key = key
        self.conversationKey = conversationKey
        self.peer = peer
        self.title = title
        self.place = place
        self.rect = rect
        self.view = view
        self.cornerRadius = cornerRadius
        self.contextTarget = contextTarget
        self.attach = attach
    }
}

public final class AIAssistantAttachment {
    public struct Command {
        public let text: String
        public let description: String
        public let run: () -> Void

        public init(text: String, description: String, run: @escaping () -> Void) {
            self.text = text
            self.description = description
            self.run = run
        }
    }

    public struct TurnError: Error {
        public let message: String

        public init(_ message: String) {
            self.message = message
        }
    }

    public struct TurnHandler {
        public let run: (
            _ prompt: String,
            _ onProgress: @escaping ([String: Any]) -> Void,
            _ onDelta: @escaping (String) -> Void,
            _ completion: @escaping (Result<String, TurnError>) -> Void
        ) -> (() -> Void)

        public init(run: @escaping (
            _ prompt: String,
            _ onProgress: @escaping ([String: Any]) -> Void,
            _ onDelta: @escaping (String) -> Void,
            _ completion: @escaping (Result<String, TurnError>) -> Void
        ) -> (() -> Void)) {
            self.run = run
        }
    }

    public let key: String
    public let title: String
    public let chipLabel: String
    public let symbol: String
    public let zone: AssistantContextZone
    public let context: () -> String?
    public let commands: [Command]
    public let onDetach: (() -> Void)?
    public let turnHandler: TurnHandler?

    public var chipTitle: String {
        "Working with: \(chipLabel)"
    }

    public init(
        key: String,
        title: String,
        chipLabel: String? = nil,
        symbol: String? = nil,
        zone: AssistantContextZone = .window,
        context: @escaping () -> String?,
        commands: [Command],
        onDetach: (() -> Void)? = nil,
        turnHandler: TurnHandler? = nil
    ) {
        self.key = key
        self.title = title
        let resolvedLabel = (chipLabel ?? title).trimmingCharacters(in: .whitespacesAndNewlines)
        self.chipLabel = resolvedLabel.isEmpty ? title : resolvedLabel
        self.symbol = symbol ?? zone.defaultSymbol
        self.zone = zone
        self.context = context
        self.commands = commands
        self.onDetach = onDetach
        self.turnHandler = turnHandler
    }
}
