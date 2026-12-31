import Foundation
import TelegramCore
#if !SHARE
import LoomApp; import LoomUI
#endif

public struct CachedSearchMessages : Equatable {
    public var result: SearchMessagesResult
    public var state: SearchMessagesState
    public init(result: SearchMessagesResult, state: SearchMessagesState) {
        self.result = result
        self.state = state
    }
}

#if !SHARE
public protocol WindowPanes: AnyObject {
    var offersEmoji: Bool { get }
    var showsEmoji: Bool { get }
    func focusEmoji(_ visible: Bool, animated: Bool)
    func setTopics(owner: LoomScreenHost, page: LoomScreenHost?, open: Bool)
}
#endif

public final class AccountContextBindings {
    #if !SHARE
    public let rootNavigation: () -> LoomNavigationHost
    public let mainController: () -> LoomController
    public let entertainment: () -> LoomController?
    public let globalSearch:(String, EnginePeer.Id?, CachedSearchMessages?)->Void
    public let switchSplitLayout:(LoomSplitState)->Void
    public let needFullsize:()->Void
    public var doGlobalBackgroundAction: () -> Void = { }
    public weak var panes: (any WindowPanes)?
    public init(rootNavigation: @escaping() -> LoomNavigationHost = { fatalError() }, mainController: @escaping() -> LoomController = { fatalError() }, globalSearch: @escaping(String, EnginePeer.Id?, CachedSearchMessages?) -> Void = { _, _, _ in fatalError() }, entertainment: @escaping () -> LoomController? = { nil }, switchSplitLayout: @escaping(LoomSplitState)->Void = { _ in fatalError() }, needFullsize: @escaping() -> Void = { fatalError() }) {
        self.rootNavigation = rootNavigation
        self.mainController = mainController
        self.globalSearch = globalSearch
        self.entertainment = entertainment
        self.switchSplitLayout = switchSplitLayout
        self.needFullsize = needFullsize
    }
    #else
    public init() {}
    #endif
}
