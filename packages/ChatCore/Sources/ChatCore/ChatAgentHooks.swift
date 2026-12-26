import Postbox
import SwiftSignalKit
import TelegramContext
import ChatModeTypes

public enum ChatAgentTextEvent {
    case send
    case edit
    case caption
    case poll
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
    public var transformInAccount: ((_ account: Int64?, _ peerId: PeerId, _ event: ChatAgentTextEvent, _ text: String) -> Signal<String, NoError>?)?
    public var observeInAccount: ((_ account: Int64?, _ peerId: PeerId?, _ title: String, _ event: ChatAgentEvent) -> Void)?
    public var messageShortcuts: ((_ context: any AccountContextProtocol, _ message: Message) -> [ChatCustomActionChip]?)?

    public init(transformInAccount: ((Int64?, PeerId, ChatAgentTextEvent, String) -> Signal<String, NoError>?)? = nil,
                observeInAccount: ((Int64?, PeerId?, String, ChatAgentEvent) -> Void)? = nil,
                messageShortcuts: ((any AccountContextProtocol, Message) -> [ChatCustomActionChip]?)? = nil) {
        self.transformInAccount = transformInAccount
        self.observeInAccount = observeInAccount
        self.messageShortcuts = messageShortcuts
    }

    public var transform: ((_ peerId: PeerId, _ event: ChatAgentTextEvent, _ text: String) -> Signal<String, NoError>?)? {
        transformInAccount.map { transform in { transform(nil, $0, $1, $2) } }
    }

    public var observe: ((_ peerId: PeerId?, _ title: String, _ event: ChatAgentEvent) -> Void)? {
        observeInAccount.map { observe in { observe(nil, $0, $1, $2) } }
    }

    public private(set) static var shared = ChatAgentHooks()

    public static func install(_ hooks: ChatAgentHooks) {
        shared = hooks
    }
}
