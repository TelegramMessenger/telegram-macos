import TelegramCore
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

public extension AppAction {
    static var chatAgentPairedInlineBot: AppAction<Void, Signal<EngineRawPeer?, NoError>> { .init("chatAgent.pairedInlineBot") }
}

public enum ChatAgentHooks {
    public static var transformInAccount: ((_ account: Int64?, _ peerId: EnginePeer.Id, _ event: ChatAgentTextEvent, _ text: String) -> Signal<String, NoError>?)? = nil
    public static var observeInAccount: ((_ account: Int64?, _ peerId: EnginePeer.Id?, _ title: String, _ event: ChatAgentEvent) -> Void)? = nil
    public static var messageShortcuts: ((_ context: any AccountContextProtocol, _ message: EngineRawMessage) -> [ChatCustomActionChip]?)? = nil

    public static var transform: ((_ peerId: EnginePeer.Id, _ event: ChatAgentTextEvent, _ text: String) -> Signal<String, NoError>?)? {
        transformInAccount.map { transform in { transform(nil, $0, $1, $2) } }
    }

    public static var observe: ((_ peerId: EnginePeer.Id?, _ title: String, _ event: ChatAgentEvent) -> Void)? {
        observeInAccount.map { observe in { observe(nil, $0, $1, $2) } }
    }
}
