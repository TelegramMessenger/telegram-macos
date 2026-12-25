import AppWiring
import ChatListUI
import ChatUI
import FeatureNavigation
import Foundation
import InputDataUI
import LoomSignalBridge
import LoomUI
import PlatformServices
import TelegramContext

final class MainWindow {
    let appearance: WindowAppearance
    let pages: LoomNavigationHost
    private let shell: AppShell<StartContext>
    private let panes: MainPanes<StartContext>
    private let ordinaryEmpty: LoomScreenHost
    private var empty: LoomScreenHost

    init(_ context: StartContext, window: PortableWindow, first: LaunchNavigation?) {
        let empty = HiddenChatsCoordinator.emptyPage(context, isPrivate: false)
        let pages = MainPanes<StartContext>.pages(empty, in: window), shell = AppShell(context)
        let panes = MainPanes(context, frame: window.root.bounds, shell: shell, pages: pages, cursor: { _ in "resizeLeftRight" }), columns = panes.columns
        let appearance = WindowAppearance(split: columns.split, pages: pages)
        (self.appearance, self.pages, self.shell, self.panes, ordinaryEmpty, self.empty) = (appearance, pages, shell, panes, empty, empty)
        columns.emptyPage = { [weak self] in self?.empty ?? empty }
        panes.bind(turnWallpaper: appearance.turnWallpaper)
        panes.installKeys(in: window)
        var hooks = FeatureNavigationHooks.shared
        hooks.isEmptyChatController = { $0 === empty }
        FeatureNavigationHooks.install(hooks)
        window.rootController = pages
        context.sharedContext.lock.installShortcut(in: context, for: self)
        columns.start()
        columns.split.layout()
        columns.split.view.frame = window.root.bounds
        window.root.addSubview(columns.split.view)
        context.panes = panes
        panes.follow()
        panes.prepare(first)
        panes.open()
        appearance.applyTheme()
        DispatchQueue.main.async { shell.preloadNews() }
    }

    func showEmptyPage(isPrivate: Bool) {
        let previous = empty, context = shell.context
        empty = isPrivate ? HiddenChatsCoordinator.emptyPage(context, isPrivate: true) : ordinaryEmpty
        HiddenChatsCoordinator.replaceEmptyPage(previous, with: empty, in: pages, context: context)
    }

    func hide(_ isHidden: Bool) { panes.columns.split.view.isHidden = isHidden }

    func saveChat(until deadline: DispatchTime) { ChatController<StartContext>.binding(pages.controller)?.saveBeforeLeaving(until: deadline) }

    func close() { panes.columns.split.view.removeFromSuperview() }
}
