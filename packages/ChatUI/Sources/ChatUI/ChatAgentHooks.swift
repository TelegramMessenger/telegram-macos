import Foundation
import Postbox
import SwiftSignalKit
import TelegramContext
import ChatModeTypes

public enum ChatAgentTextEvent {
    case send
    case edit
    case caption
    case story
}

public enum ChatAgentEvent {
    case chatOpened
    case messageSent(text: String)
    case linkOpened(url: String)
}

public extension AppAction where Input == Void, Output == Signal<Peer?, NoError> {
    static var chatAgentPairedInlineBot: Self { .init("chatAgent.pairedInlineBot") }
}

public struct ChatAgentHooks {
    public var transform: ((_ peerId: PeerId, _ event: ChatAgentTextEvent, _ text: String) -> Signal<String, NoError>?)?
    public var observe: ((_ peerId: PeerId?, _ title: String, _ event: ChatAgentEvent) -> Void)?
    public var messageShortcuts: ((_ context: any AccountContextProtocol, _ message: Message) -> [ChatCustomActionChip]?)?

    public init(transform: ((_ peerId: PeerId, _ event: ChatAgentTextEvent, _ text: String) -> Signal<String, NoError>?)? = nil, observe: ((_ peerId: PeerId?, _ title: String, _ event: ChatAgentEvent) -> Void)? = nil, messageShortcuts: ((_ context: any AccountContextProtocol, _ message: Message) -> [ChatCustomActionChip]?)? = nil) {
        self.transform = transform
        self.observe = observe
        self.messageShortcuts = messageShortcuts
    }

    public private(set) static var shared = ChatAgentHooks()

    public static func install(_ hooks: ChatAgentHooks) {
        shared = hooks
    }
}
