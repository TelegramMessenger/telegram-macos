import Foundation
import TGUIKit

public final class MainSettingsReturn {
    public private(set) weak var returnController: AnyObject?
    public private(set) weak var returnSidebar: AnyObject?
    public private(set) weak var entryController: AnyObject?

    public init() {}

    public func arm(returnController: AnyObject?, sidebar: AnyObject?, entry: AnyObject?) {
        self.returnController = returnController
        self.returnSidebar = sidebar
        self.entryController = entry
    }

    public func clear() {
        returnController = nil
        returnSidebar = nil
        entryController = nil
    }

    public func navigationChanged(isSettingsTab: Bool, current: AnyObject?, entryInStack: (AnyObject?) -> Bool) -> AnyObject?? {
        guard isSettingsTab, returnController != nil else { return nil }
        guard current === returnController else {
            if !entryInStack(entryController) {
                clear()
            }
            return nil
        }
        let sidebar = returnSidebar
        clear()
        return .some(sidebar)
    }
}

public enum MainAIAssistantReturnStep<Location> {
    case none
    case chat(Location)
    case close
}

public struct MainAIAssistantReturn<Location> {
    private enum Target {
        case chat(Location)
        case empty
    }

    private var target: Target?

    public init() {}

    public mutating func enter(isAssistantChat: Bool, historyChat: Location?, isEmptyPane: Bool) {
        guard !isAssistantChat else { return }
        if let historyChat {
            target = .chat(historyChat)
        } else if isEmptyPane {
            target = .empty
        } else {
            target = nil
        }
    }

    public mutating func leave(isAssistantChat: Bool) -> MainAIAssistantReturnStep<Location> {
        guard let target else { return .none }
        self.target = nil
        guard isAssistantChat else { return .none }
        switch target {
        case let .chat(location):
            return .chat(location)
        case .empty:
            return .close
        }
    }
}

public struct MainRoutingTarget {
    let layout: () -> SplitViewState
    let rootStackCount: () -> Int
    let closeRoot: () -> Void
    let closeOwnNavigation: () -> Void
    let needFullsize: () -> Void
    let switchSplitLayout: (SplitViewState) -> Void
    let currentTab: () -> ViewController?
    let isChatsTabCurrent: () -> Bool
    let chatsTop: () -> ViewController?
    let isSettings: (ViewController) -> Bool
    let selectTab: (Int) -> Void
    let chatIndex: () -> Int
    let settingsIndex: () -> Int
    let callsIndex: () -> Int?

    public init(
        layout: @escaping () -> SplitViewState,
        rootStackCount: @escaping () -> Int,
        closeRoot: @escaping () -> Void,
        closeOwnNavigation: @escaping () -> Void,
        needFullsize: @escaping () -> Void,
        switchSplitLayout: @escaping (SplitViewState) -> Void,
        currentTab: @escaping () -> ViewController?,
        isChatsTabCurrent: @escaping () -> Bool,
        chatsTop: @escaping () -> ViewController?,
        isSettings: @escaping (ViewController) -> Bool,
        selectTab: @escaping (Int) -> Void,
        chatIndex: @escaping () -> Int,
        settingsIndex: @escaping () -> Int,
        callsIndex: @escaping () -> Int?
    ) {
        self.layout = layout
        self.rootStackCount = rootStackCount
        self.closeRoot = closeRoot
        self.closeOwnNavigation = closeOwnNavigation
        self.needFullsize = needFullsize
        self.switchSplitLayout = switchSplitLayout
        self.currentTab = currentTab
        self.isChatsTabCurrent = isChatsTabCurrent
        self.chatsTop = chatsTop
        self.isSettings = isSettings
        self.selectTab = selectTab
        self.chatIndex = chatIndex
        self.settingsIndex = settingsIndex
        self.callsIndex = callsIndex
    }
}

public protocol MainChatListRouting: AnyObject {
    func openChat(_ index: Int, force: Bool)
    func makeDownloadSearch()
}

extension ChatListController: MainChatListRouting {}

public enum MainRouting {
    public static func focusSearch(animated: Bool, text: String?, in target: MainRoutingTarget) {
        guard target.layout() != .minimisize else { return }
        let animated = animated && (target.layout() != .single || target.rootStackCount() == 1)
        if target.layout() == .single {
            target.closeRoot()
        }
        if let current = target.currentTab() {
            if target.isSettings(current) {
                target.selectTab(target.chatIndex())
            }
            target.currentTab()?.focusSearch(animated: animated, text: text)
        }
    }

    public static func makeDownloadSearch(in target: MainRoutingTarget) {
        guard target.isChatsTabCurrent() else { return }
        activeChatList(top: target.chatsTop())?.makeDownloadSearch()
    }

    public static func openChat(_ index: Int, force: Bool, in target: MainRoutingTarget) {
        guard target.isChatsTabCurrent() else { return }
        activeChatList(top: target.chatsTop())?.openChat(index, force: force)
    }

    private static func activeChatList(top: ViewController?) -> MainChatListRouting? {
        if let chatList = top as? MainChatListRouting {
            return chatList
        }
        return (top as? MainTabContainer)?.current as? MainChatListRouting
    }

    public static func showPreferences(in target: MainRoutingTarget) {
        if target.layout() == .minimisize {
            target.needFullsize()
        }
        guard target.layout() != .minimisize else { return }
        if target.layout() == .single {
            target.closeOwnNavigation()
        }
        target.selectTab(target.settingsIndex())
    }

    public static func showCalls(in target: MainRoutingTarget) {
        guard let index = target.callsIndex() else { return }
        target.switchSplitLayout(.dual)
        guard target.layout() != .minimisize else { return }
        if target.layout() == .single {
            target.closeOwnNavigation()
        }
        target.selectTab(index)
    }
}
