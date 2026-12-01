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

public struct ChatAgentHooks {
    public var transform: ((_ peerId: PeerId, _ event: ChatAgentTextEvent, _ text: String) -> Signal<String, NoError>?)?
    public var observe: ((_ peerId: PeerId?, _ title: String, _ event: ChatAgentEvent) -> Void)?
    public var messageShortcuts: ((_ context: any AccountContextProtocol, _ message: Message) -> [ChatCustomActionChip]?)?
    public var pairedInlineBot: ((_ context: any AccountContextProtocol) -> Signal<Peer?, NoError>)?

    public init(transform: ((_ peerId: PeerId, _ event: ChatAgentTextEvent, _ text: String) -> Signal<String, NoError>?)? = nil, observe: ((_ peerId: PeerId?, _ title: String, _ event: ChatAgentEvent) -> Void)? = nil, messageShortcuts: ((_ context: any AccountContextProtocol, _ message: Message) -> [ChatCustomActionChip]?)? = nil, pairedInlineBot: ((_ context: any AccountContextProtocol) -> Signal<Peer?, NoError>)? = nil) {
        self.transform = transform
        self.observe = observe
        self.messageShortcuts = messageShortcuts
        self.pairedInlineBot = pairedInlineBot
    }

    public private(set) static var shared = ChatAgentHooks()

    public static func install(_ hooks: ChatAgentHooks) {
        shared = hooks
    }
}
