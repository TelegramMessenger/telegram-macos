import ChatListUI
import ChatUI
import Foundation
import InAppSettings
import InputDataUI
import LoomSignalBridge
import LoomUI
import PlatformServices
import TelegramContext
import WindowChrome

final class MainWindow {
    let pages: LoomNavigationHost
    private let shell: MainShellCore<StartContext>
    private let columns: WindowColumns

    init(_ context: StartContext, window: PortableWindow) {
        let empty = LoomScreens.controller("widget.emptychat", context: context) as? LoomScreenHost ?? Self.blank()
        let pages = LoomNavigationHost(empty, window), shell = MainShellCore(context)
        let columns = WindowColumns(frame: window.root.bounds, list: { shell.root }, content: pages,
                                    settings: .init(width: { FastSettings.leftColumnWidth }, setWidth: FastSettings.updateLeftColumnWidth,
                                                    isNarrow: { FastSettings.isMinimisize }, setNarrow: { FastSettings.isMinimisize = $0 }), cursor: { _ in "resizeLeftRight" })
        (self.pages, self.shell, self.columns) = (pages, shell, columns)
        pages.backgroundColor = .clear
        pages.pushInterceptor = { [weak window] page in window.map { LoomSkinHost.routePush(page, in: $0) } ?? false }
        columns.emptyPage = { empty }
        columns.canFold = { shell.isCanMinimisize() }
        columns.didChange = { [weak context] in context?.layout = $0.legacy }
        context.bindings = AccountContextBindings(rootNavigation: { pages }, mainController: { shell.root }, globalSearch: { query, peerId, cached in
            shell.showChatList()
            shell.globalSearch(query, peerId: peerId, cached: cached)
        }, entertainment: { LoomScreenHost() }, switchSplitLayout: { [weak split = columns.split] state in
            split?.state = state.loom
            split?.needsLayout = true
        }, needFullsize: { [weak split = columns.split] in split?.needFullsize() })
        window.rootController = pages
        columns.start()
        columns.split.layout()
        columns.split.view.frame = window.root.bounds
        window.root.addSubview(columns.split.view)
        shell.showChatList()
    }

    private static func blank() -> LoomScreenHost {
        let page = LoomScreenHost()
        page.barHeight = 0
        return page
    }

    func saveChat(until deadline: DispatchTime) { ChatController<StartContext>.binding(pages.controller)?.saveBeforeLeaving(until: deadline) }
    func close() { columns.split.view.removeFromSuperview() }
}
