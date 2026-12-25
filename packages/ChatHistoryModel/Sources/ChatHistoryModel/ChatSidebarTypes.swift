import Foundation
import LoomUI
import Postbox
import TelegramCore

public enum ChatSidebarKind: Equatable {
    case forum
    case savedMessages
    case channelMessages

    public var showsNewTopic: Bool { self == .forum }
    public var usesSourceChats: Bool { self != .forum }
}

public protocol ForumSidebarRowsContent: AnyObject {
    func control(for slot: String) -> LoomNativeControl?
    func setBackingScale(_ scale: CGFloat)
    func update(items: [EngineChatList.Item], selectedThreadId: Int64?, kind: ChatSidebarKind, parentPeer: EngineRenderedPeer)
    func search(query: String?, peerId: PeerId)
    func selectSearchResult()
}
