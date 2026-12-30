import Foundation
import LoomUI
import TelegramCore

public enum ChatSidebarKind: String {
    case forum
    case savedMessages = "saved"
    case channelMessages = "channel"

    public var showsNewTopic: Bool { self == .forum }
    public var usesSourceChats: Bool { self != .forum }
}

public protocol ForumSidebarRowsContent: AnyObject {
    func control(for slot: String) -> LoomNativeControl?
    func setBackingScale(_ scale: CGFloat)
    func update(items: [EngineChatList.Item], selectedThreadId: Int64?, kind: ChatSidebarKind, parentPeer: EngineRenderedPeer)
    func search(query: String?, peerId: EnginePeer.Id)
    func selectSearchResult()
}
