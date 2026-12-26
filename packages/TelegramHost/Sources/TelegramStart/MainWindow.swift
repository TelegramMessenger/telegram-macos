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
import WebAppUI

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
        panes.bind { [weak appearance] in appearance?.turnWallpaper() }
        panes.installKeys(in: window)
        panes.foldersMoved = { [weak window, weak panes] delta, right in
            guard let window, let panes else { return }
            let movable = ProcessInfo.processInfo.environment["WAYLAND_DISPLAY"]?.isEmpty != false
            let change = folderWindow(window.frame, screen: window.visibleScreenFrame, fixed: window.isFullScreen == true, width: panes.foldersWidth, delta: delta, onRight: right, movable: movable)
            window.minSize = change.minimum
            if let frame = change.frame { window.setFrame(frame, display: true) }
        }
        FeatureNavigationHooks.isEmptyChatController = HiddenChatsCoordinator.isEmptyPage
        window.rootController = pages
        context.sharedContext.lock.installShortcut(in: context, for: self)
        installSearch("quick_search", in: window) { [weak context] in _ = context.map { LoomScreens.open("quick.switcher", context: $0) } }
        installSearch("global_search", in: window) { [weak shell] in shell?.focusSearch(animated: true) }
        columns.start()
        columns.split.layout()
        columns.split.view.frame = window.root.bounds
        window.root.addSubview(columns.split.view, positioned: .below, relativeTo: window.root.subviews.first)
        context.panes = panes
        panes.follow()
        panes.prepare(first)
        panes.open()
        context.sharedContext.showRunning(in: context)
        BrowserStateContext.focus([context.account.id])
        appearance.applyTheme()
        DispatchQueue.main.async { shell.preloadNews() }
    }

    private func installSearch(_ command: String, in window: PortableWindow, open: @escaping () -> Void) {
        let lock = shell.context.sharedContext.lock
        window.set(shortcut: command, with: self) { [weak window] _ in
            guard let window, !lock.state.isLocked, !LoomModals.has(in: window) else { return .rejected }
            open()
            return .invoked
        }
    }

    func showEmptyPage(isPrivate: Bool) {
        let previous = empty, context = shell.context
        empty = isPrivate ? HiddenChatsCoordinator.emptyPage(context, isPrivate: true) : ordinaryEmpty
        HiddenChatsCoordinator.replaceEmptyPage(previous, with: empty, in: pages, context: context)
    }

    func hide(_ isHidden: Bool) { panes.columns.split.view.isHidden = isHidden }

    func saveChat(until deadline: DispatchTime) { ChatController<StartContext>.binding(pages.controller)?.saveBeforeLeaving(until: deadline) }

    func close() {
        panes.columns.split.view.removeFromSuperview()
        BrowserStateContext.focus([])
    }
}
