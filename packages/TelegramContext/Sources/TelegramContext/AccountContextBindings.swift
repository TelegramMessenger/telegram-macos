import Foundation
import Postbox
import TelegramCore
import LoomAppKit
import TGUIKit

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
    public let rootNavigation: () -> MajorNavigationController
    public let mainController: () -> LoomController
    public let globalSearch:(String, PeerId?, CachedSearchMessages?)->Void
    public let switchSplitLayout:(SplitViewState)->Void
    public let entertainment:()->LoomController
    public let needFullsize:()->Void
    public let displayUpgradeProgress:(CGFloat)->Void
    public var setGlobalBackgroundMode: (TableBackgroundMode?) -> Void = { _ in }
    public var doGlobalBackgroundAction: () -> Void = { }
    public init(rootNavigation: @escaping() -> MajorNavigationController = { fatalError() }, mainController: @escaping() -> LoomController = { fatalError() }, globalSearch: @escaping(String, PeerId?, CachedSearchMessages?) -> Void = { _, _, _ in fatalError() }, entertainment: @escaping()->LoomController = { fatalError() }, switchSplitLayout: @escaping(SplitViewState)->Void = { _ in fatalError() }, needFullsize: @escaping() -> Void = { fatalError() }, displayUpgradeProgress: @escaping(CGFloat)->Void = { _ in fatalError() }) {
        self.rootNavigation = rootNavigation
        self.mainController = mainController
        self.globalSearch = globalSearch
        self.entertainment = entertainment
        self.switchSplitLayout = switchSplitLayout
        self.needFullsize = needFullsize
        self.displayUpgradeProgress = displayUpgradeProgress
    }
    #else
    public init() {}
    #endif
}
