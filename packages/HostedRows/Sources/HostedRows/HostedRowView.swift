import InputDataUI
import PlatformServices; import FoundationUtils; import TelegramTheme
import Foundation
import LoomApp
import SwiftSignalKit

public final class HostedRowView {
    private let screen: LoomEmbeddedScreen
    public var view: any LoomPageView { screen.platformView }

    public private(set) var item: HostedRowItem?
    private var menuDisposable: MetaDisposable?
    private var menuVersion: UInt64 = 0
    private var menuRequestActive = false

    public init?(frame: CGRect) {
        let theme: LoomTheme = presentation.colors.isDark ? .dark : .light
        let environment = LoomUIEnvironment { LoomUIContext(theme: theme, localize: { $0 }) }
        guard let screen = LoomEmbeddedScreen(.bundled(id: "hosted.row", bundle: .module), environment: environment, account: nil, frame: frame,
                                              automaticallyUpdatesAppearance: false, prefetchImages: false) else { return nil }
        self.screen = screen
        view.autoresizingMask = []
        view.layer?.masksToBounds = true
        screen.onEvent = { [weak self] action, values in
            if action == "menu" { self?.view.menuInput.map { self?.showContextMenu($0) } } else { self?.item?.performSpoken(action, values) }
        }
        view.hostHitTest = { [weak self] _, fallback in
            let hit = fallback()
            return hit === self?.view && self?.item?.allowsBackgroundHit == false ? nil : hit
        }
    }

    public func set(item: HostedRowItem, animated _: Bool = false) {
        let cancelRequest = menuRequestActive && self.item?.stableId != item.stableId
        self.item = item
        if cancelRequest {
            cancelMenuRequest()
        }
        screen.set("fill", .string(item.backdorColor.loomSRGBHex))
        screen.set("row", item.spoken)
    }

    public func accessibilityPerformShowMenu() -> Bool {
        guard let window = view.hostWindow, item != nil,
              let event = Platform.current.input.pointerEvent(.rightMouseDown, at: view.convert(view.bounds.center, to: nil), in: window) else { return false }
        showContextMenu(event)
        return true
    }

    private func cancelMenuRequest() {
        guard menuRequestActive else { return }
        menuVersion &+= 1
        menuRequestActive = false
        menuDisposable?.set(nil)
    }

    public func showContextMenu(_ event: PlatformInputEvent) {
        menuVersion &+= 1
        let version = menuVersion
        menuRequestActive = true
        menuDisposable?.set(nil)
        guard let item else {
            menuRequestActive = false
            return
        }
        let disposable = menuDisposable ?? MetaDisposable()
        menuDisposable = disposable
        let items = item.menuItems(in: view.convert(event.locationInWindow, from: nil)) |> deliverOnMainQueue |> take(1)
        let request = combineLatest(queue: .mainQueue(), items, item.menuAdditionView, item.menuSideView).start(next: { [weak self, weak item] items, topWindow, sideWindow in
            guard let self, let item, self.menuVersion == version else { return }
            let menu = LoomMenuHost.menu(items, presentation: item.menuPresentation)
            menu.options.topWindow = topWindow
            menu.options.sideWindow = sideWindow
            menu.options.onClose = { [weak self] in
                self?.cancelMenuRequest()
            }
            LoomMenuHost.present(menu, event: event, for: self.view)
        }, completed: { [weak self] in
            guard let self, self.menuVersion == version else { return }
            self.menuRequestActive = false
        })
        if menuVersion == version {
            disposable.set(request)
        } else {
            request.dispose()
        }
    }

    deinit {
        menuDisposable?.dispose()
    }
}
