import Foundation
import PlatformServices
import LoomApp
import TelegramCore

public struct AIFloatingWindowTarget {
    public let key: String
    public let peer: EngineRawPeer?
    public let title: String
    public let place: String
    public let rect: NSRect
    public let view: PlatformHost
    public let cornerRadius: CGFloat
    public let conversationKey: String?
    public private(set) weak var contextWindow: LoomHostWindow?
    public let attach: (AIAssistantChatContents) -> Void

    public init(
        key: String,
        peer: EngineRawPeer?,
        title: String,
        place: String,
        rect: NSRect,
        view: PlatformHost,
        cornerRadius: CGFloat,
        conversationKey: String? = nil,
        contextWindow: LoomHostWindow? = nil,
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
        self.contextWindow = contextWindow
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

    public let key: String
    public let title: String
    public let chipLabel: String
    public let symbol: String
    public let context: () -> String?
    public let commands: [Command]
    public let onDetach: (() -> Void)?

    public var chipTitle: String {
        "Working with: \(chipLabel)"
    }

    public init(
        key: String,
        title: String,
        chipLabel: String? = nil,
        symbol: String = "macwindow",
        context: @escaping () -> String?,
        commands: [Command],
        onDetach: (() -> Void)? = nil
    ) {
        self.key = key
        self.title = title
        let resolvedLabel = (chipLabel ?? title).trimmingCharacters(in: .whitespacesAndNewlines)
        self.chipLabel = resolvedLabel.isEmpty ? title : resolvedLabel
        self.symbol = symbol
        self.context = context
        self.commands = commands
        self.onDetach = onDetach
    }
}
