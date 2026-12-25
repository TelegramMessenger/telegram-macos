import InputDataUI
import PlatformServices; import FoundationUtils; import TelegramTheme
import LoomUI
import SwiftSignalKit

private let hostedRowMotion = LoomKeyframePlayer(bundled: "hosted.row.motion", bundle: .module)

public final class HostedRowView {
    private let screen: LoomEmbeddedScreen
    public var view: LoomView { screen.view }

    private var focusLayer: SimpleLayer?

    public private(set) var item: HostedRowItem?
    private var menuDisposable: MetaDisposable?
    private var menuVersion: UInt64 = 0
    private var menuRequestActive = false
    private var appliedFill: String?
    public private(set) var isShowingMenu = false

    public init?(frame: CGRect) {
        let theme: LoomTheme = presentation.colors.isDark ? .dark : .light
        let environment = LoomUIEnvironment { LoomUIContext(theme: theme, localize: { $0 }) }
        guard let screen = LoomEmbeddedScreen(.bundled(id: "hosted.row", bundle: .module), environment: environment, account: nil, frame: frame,
                                              automaticallyUpdatesAppearance: false, prefetchImages: false) else { return nil }
        self.screen = screen
        let view = screen.view
        view.autoresizingMask = []
        view.acceptsFocus = false
        view.layer?.masksToBounds = true
        screen.onEvent = { [weak self, weak view] action, _ in
            guard action == "menu", let event = (view?.menuEvent as LoomInputEvent?)?.platformEvent else { return }
            self?.showContextMenu(event)
        }
        view.hostHitTest = { [weak self, weak view] _, fallback in
            let hit = fallback()
            return hit === view && self?.item?.allowsBackgroundHit == false ? nil : hit
        }
        view.hostAccessibilityIsElement = { [weak self] in self?.isAccessibilityElement() ?? false }
        view.hostAccessibilityChildren = { [weak self] defaults in
            guard let self, Platform.accessibilityTreeEnabled else { return nil }
            if self.item?.accessibilityIsSpacer == true || self.isAccessibilityElement() { return [] }
            return defaults()
        }
        Hosts.current.onAccessibility(view, press: { [weak self] in self?.item?.accessibilityPerformPress() ?? false },
                             showMenu: { [weak self] in self?.accessibilityPerformShowMenu() ?? false })
    }

    public func set(item: HostedRowItem, animated _: Bool = false) {
        let cancelRequest = menuRequestActive && self.item?.stableId != item.stableId
        self.item = item
        if cancelRequest {
            cancelMenuRequest()
        }
        let fill = item.backdorColor.loomSRGBHex
        if fill != appliedFill {
            appliedFill = fill
            view.runtime.set("fill", .string(fill))
        }
        Hosts.current.setAccessibility(view, role: Platform.accessibilityTreeEnabled ? item.accessibilityRole ?? .group : nil, actions: item.accessibilityCustomActions)
        view.setAccessibilityLabel(item.accessibilitySpokenLabel)
        view.setAccessibilityValue(item.accessibilitySpokenValue)
        view.setAccessibilityHelp(item.accessibilityHelp)
        view.setAccessibilitySelected(item.accessibilityIsSelected)
        view.setAccessibilityEnabled(item.accessibilityIsEnabled)
    }

    public func isAccessibilityElement() -> Bool {
        Platform.accessibilityTreeEnabled && item?.accessibilityHasContent == true && item?.accessibilityIsSpacer != true
    }

    public func accessibilityPerformShowMenu() -> Bool {
        guard let window = view.hostWindow, item != nil else { return false }
        let point = view.convert(view.bounds.center, to: nil)
        guard let event = Platform.current.input.pointerEvent(.rightMouseDown, at: point, in: window) else { return false }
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
        isShowingMenu = false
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
                self?.isShowingMenu = false
                self?.cancelMenuRequest()
            }
            self.isShowingMenu = true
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

    public func focusAnimation(_: AnyHashable?, text _: String?, range _: NSRange? = nil) {
        guard let layer = view.layer else { return }
        let highlight = focusLayer ?? SimpleLayer(frame: view.bounds)
        let from = Double(highlight.presentation()?.opacity ?? 0)
        if focusLayer == nil {
            highlight.backgroundColor = presentation.colors.focusAnimationColor.cgColor
            highlight.zPosition = 2
            layer.addSublayer(highlight)
            focusLayer = highlight
        }
        hostedRowMotion.play("focusPulse", [.double(from), .double(ContainerLayout.metric("focusPulse"))], [.hold("focus", on: highlight)]) { [weak self, weak highlight] in
            guard let self, let highlight, self.focusLayer === highlight else { return }
            highlight.removeFromSuperlayer()
            self.focusLayer = nil
        }
    }

    deinit {
        menuDisposable?.dispose()
    }
}
