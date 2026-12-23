import Foundation
import Postbox
import TelegramCore
#if !SHARE
import LoomUI
#endif

public struct CachedSearchMessages : Equatable {
    public var result: SearchMessagesResult
    public var state: SearchMessagesState
    public init(result: SearchMessagesResult, state: SearchMessagesState) {
        self.result = result
        self.state = state
    }
}

public final class AccountContextBindings {
    #if !SHARE
    #if os(macOS)
    public let rootNavigation: () -> LoomNavigationHost
    public let mainController: () -> LoomController
    public let entertainment:()->LoomController
    #endif
    public let globalSearch:(String, PeerId?, CachedSearchMessages?)->Void
    public let switchSplitLayout:(SplitViewState)->Void
    public let needFullsize:()->Void
    public var doGlobalBackgroundAction: () -> Void = { }
    #if os(macOS)
    public init(rootNavigation: @escaping() -> LoomNavigationHost = { fatalError() }, mainController: @escaping() -> LoomController = { fatalError() }, globalSearch: @escaping(String, PeerId?, CachedSearchMessages?) -> Void = { _, _, _ in fatalError() }, entertainment: @escaping()->LoomController = { fatalError() }, switchSplitLayout: @escaping(SplitViewState)->Void = { _ in fatalError() }, needFullsize: @escaping() -> Void = { fatalError() }) {
        self.rootNavigation = rootNavigation
        self.mainController = mainController
        self.globalSearch = globalSearch
        self.entertainment = entertainment
        self.switchSplitLayout = switchSplitLayout
        self.needFullsize = needFullsize
    }
    #else
    public init(globalSearch: @escaping (String, PeerId?, CachedSearchMessages?) -> Void, switchSplitLayout: @escaping (SplitViewState) -> Void, needFullsize: @escaping () -> Void) {
        self.globalSearch = globalSearch
        self.switchSplitLayout = switchSplitLayout
        self.needFullsize = needFullsize
    }
    #endif
    #else
    public init() {}
    #endif
}
