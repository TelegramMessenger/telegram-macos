import Cocoa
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
    public let attach: (AIAssistantChatContents) -> Void

    public init(key: String, peer: Peer?, title: String, place: String, rect: NSRect, view: NSView, cornerRadius: CGFloat, conversationKey: String? = nil, attach: @escaping (AIAssistantChatContents) -> Void) {
        self.key = key
        self.conversationKey = conversationKey
        self.peer = peer
        self.title = title
        self.place = place
        self.rect = rect
        self.view = view
        self.cornerRadius = cornerRadius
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
    public let context: () -> String?
    public let commands: [Command]

    public init(key: String, title: String, context: @escaping () -> String?, commands: [Command]) {
        self.key = key
        self.title = title
        self.context = context
        self.commands = commands
    }
}
