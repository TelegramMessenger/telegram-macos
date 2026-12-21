import AppKit
import InputDataUI
import LoomAppKit; import ColorEquality; import FoundationUtils; import TelegramTheme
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

    public private(set) lazy var accessibilityStandIn = HostedRowAccessibilityElement(row: self)

    public init?(frame: NSRect) {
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
            guard action == "menu", let event = view?.menuEvent else { return }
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
        view.hostAccessibilityActions = [
            #selector(NSAccessibilityProtocol.accessibilityPerformPress): { [weak self] in self?.item?.accessibilityPerformPress() ?? false },
            #selector(NSAccessibilityProtocol.accessibilityPerformShowMenu): { [weak self] in self?.accessibilityPerformShowMenu() ?? false }
        ]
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
        view.setAccessibilityRole(Platform.accessibilityTreeEnabled ? item.accessibilityRole ?? .group : nil)
        view.setAccessibilityLabel(item.accessibilitySpokenLabel)
        view.setAccessibilityValue(item.accessibilitySpokenValue)
        view.setAccessibilityHelp(item.accessibilityHelp)
        view.setAccessibilitySelected(item.accessibilityIsSelected)
        view.setAccessibilityEnabled(item.accessibilityIsEnabled)
        view.setAccessibilityCustomActions(item.accessibilityCustomActions)
    }

    public func isAccessibilityElement() -> Bool {
        Platform.accessibilityTreeEnabled && item?.accessibilityHasContent == true && item?.accessibilityIsSpacer != true
    }

    public func accessibilityPerformShowMenu() -> Bool {
        guard let window = view.window, item != nil else { return false }
        let point = view.convert(NSMakePoint(view.bounds.midX, view.bounds.midY), to: nil)
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
        showContextMenu(event)
        return true
    }

    private func cancelMenuRequest() {
        guard menuRequestActive else { return }
        menuVersion &+= 1
        menuRequestActive = false
        menuDisposable?.set(nil)
    }

    public func showContextMenu(_ event: NSEvent) {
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

public final class HostedRowAccessibilityElement: NSAccessibilityElement {
    private weak var row: HostedRowView?

    init(row: HostedRowView) {
        self.row = row
        super.init()
    }

    private var view: LoomView? { row?.view }

    override public func isAccessibilityElement() -> Bool { row?.isAccessibilityElement() ?? false }
    override public func accessibilityRole() -> NSAccessibility.Role? { view?.accessibilityRole() }
    override public func accessibilitySubrole() -> NSAccessibility.Subrole? { view?.accessibilitySubrole() }
    override public func accessibilityRoleDescription() -> String? { view?.accessibilityRoleDescription() }
    override public func accessibilityLabel() -> String? { view?.accessibilityLabel() }
    override public func accessibilityTitle() -> String? { view?.accessibilityTitle() }
    override public func accessibilityValue() -> Any? { view?.accessibilityValue() }
    override public func accessibilityHelp() -> String? { view?.accessibilityHelp() }
    override public func isAccessibilityEnabled() -> Bool { view?.isAccessibilityEnabled() ?? false }
    override public func isAccessibilitySelected() -> Bool { view?.isAccessibilitySelected() ?? false }
    override public func accessibilityFrame() -> NSRect { view?.accessibilityFrame() ?? .zero }
    override public func accessibilityParent() -> Any? { view?.superview }
    override public func accessibilityWindow() -> Any? { view?.window }
    override public func accessibilityTopLevelUIElement() -> Any? { view?.window }
    override public func accessibilityChildren() -> [Any]? { [] }
    override public func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { view?.accessibilityCustomActions() }
    override public func isAccessibilityFocused() -> Bool { view?.isAccessibilityFocused() ?? false }
    override public func setAccessibilityFocused(_ accessibilityFocused: Bool) { view?.setAccessibilityFocused(accessibilityFocused) }
    override public func accessibilityPerformPress() -> Bool { row?.item?.accessibilityPerformPress() ?? false }
    override public func accessibilityPerformShowMenu() -> Bool { row?.accessibilityPerformShowMenu() ?? false }
    override public func accessibilityPerformIncrement() -> Bool { row?.item?.accessibilityPerformIncrement() ?? false }
    override public func accessibilityPerformDecrement() -> Bool { row?.item?.accessibilityPerformDecrement() ?? false }

    override public func accessibilityIndex() -> Int {
        guard let view, let table = view.superview as? NSTableView else { return 0 }
        return max(0, table.row(for: view))
    }

    override public func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformIncrement) || selector == #selector(accessibilityPerformDecrement) {
            return Platform.accessibilityTreeEnabled && row?.item?.accessibilityIsAdjustable == true
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let view else { return nil }
        let hit = view.accessibilityHitTest(point)
        return (hit as AnyObject?) === view ? self : hit
    }
}
