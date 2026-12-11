import Cocoa
import Postbox
import TGUIKit
import TelegramCore

public enum ChatSidebarKind: Equatable {
    case forum
    case savedMessages
    case channelMessages

    public var showsNewTopic: Bool { self == .forum }
    public var usesSourceChats: Bool { self != .forum }
}

public protocol ForumSidebarRowsContent: AnyObject {
    var view: NSView { get }
    var searchView: NSView { get }
    func setBackingScale(_ scale: CGFloat)
    func updateLocalizationAndTheme(theme: PresentationTheme)
    func update(items: [EngineChatList.Item], selectedThreadId: Int64?, kind: ChatSidebarKind, parentPeer: EngineRenderedPeer)
    func search(query: String?, peerId: PeerId, loadingUpdated: @escaping (Bool) -> Void)
    func selectSearchResult()
}
