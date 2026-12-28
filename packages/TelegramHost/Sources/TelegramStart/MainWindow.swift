import AppWiring
import ChatUI
import FeatureNavigation
import Foundation
import InputDataUI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import WebAppUI

final class MainWindow {
    let appearance: WindowAppearance
    let pages: LoomNavigationHost
    private let shell: AppShell<StartContext>
    private let panes: MainPanes<StartContext>
    private let ordinaryEmpty: LoomScreenHost
    private var empty: LoomScreenHost
    private let title = MetaDisposable()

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
            window.minSize = CGSize(width: change.minimum.width, height: min(change.minimum.height, TelegramStart.lowestHeight(on: Platform.current.screens.all)))
            if let frame = change.frame { window.setFrame(frame, display: true) }
        }
        FeatureNavigationHooks.isEmptyChatController = HiddenChatsCoordinator.isEmptyPage
        window.rootController = pages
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
        title.set(mainWindowTitle(context).start(next: { [weak window] in window?.setTitle($0) }))
        DispatchQueue.main.async { shell.preloadNews() }
    }

    func showEmptyPage(isPrivate: Bool) {
        let previous = empty, context = shell.context
        empty = isPrivate ? HiddenChatsCoordinator.emptyPage(context, isPrivate: true) : ordinaryEmpty
        HiddenChatsCoordinator.replaceEmptyPage(previous, with: empty, in: pages, context: context)
    }

    func hide(_ isHidden: Bool) { panes.columns.split.view.isHidden = isHidden }

    func saveChat(until deadline: DispatchTime) { ChatController<StartContext>.binding(pages.controller)?.saveBeforeLeaving(until: deadline) }

    func close() {
        title.dispose()
        shell.context.window.setTitle(appName)
        panes.columns.split.view.removeFromSuperview()
        BrowserStateContext.focus([])
    }
}
