import Foundation; import PlatformServices
import LoomUI
import LoomCore
import FoundationUtils; import Colors
import SwiftSignalKit

public extension LoomScreenHost {
    var popover: LoomPopoverHandle? { LoomPopovers.open.first { $0.controller === self } }
}

public enum LoomPopovers {
    public typealias Animation = PopoverMotion
    fileprivate static var open: [LoomPopoverHandle] = []

    public static func active(for control: LoomPresentationHost) -> LoomPopoverHandle? { open.first { $0.control === control && $0.isActive } }
    public static func has(in window: PlatformWindow) -> Bool { window.hasSheet || open.contains { $0.window === window && $0.isShown } }

    public static func closeAll(in window: PlatformWindow) {
        (window as? HandlerWindow)?.hideSheets()
        open.filter { $0.window === window }.forEach { $0.close(givingBack: false) }
    }

    @discardableResult
    public static func show(_ controller: LoomScreenHost, in loom: any LoomPageView, element id: String, edge: NSRectEdge? = nil, inset: NSPoint = .zero, hoverDelay: Double = 0, isStatic: Bool = false, animation: Animation = .classic, closeOnMouseExit: Bool = true) -> LoomPopoverHandle? {
        guard let location = loom.popoverLocation(id) else { return nil }
        return show(controller, in: loom, rect: location, edge: edge, inset: inset, hoverDelay: hoverDelay, isStatic: isStatic, animation: animation, closeOnMouseExit: closeOnMouseExit)
    }

    @discardableResult
    public static func show(_ controller: LoomScreenHost, in loom: any LoomPageView, rect: @escaping () -> NSRect?, edge: NSRectEdge? = nil, inset: NSPoint = .zero, hoverDelay: Double = 0, isStatic: Bool = false, animation: Animation = .classic, closeOnMouseExit: Bool = true) -> LoomPopoverHandle? {
        present(controller, edge, inset, hoverDelay, isStatic || !closeOnMouseExit, animation, nil) { [weak loom] in
            loom.flatMap { view in rect().map { .init(view: view, rect: $0) } }
        }
    }

    @discardableResult
    public static func show(_ controller: LoomScreenHost, for control: LoomPresentationHost, edge: NSRectEdge? = nil, inset: NSPoint = .zero, isStatic: Bool = false, animation: Animation = .classic, tracking: (() -> CGRect?)? = nil) -> LoomPopoverHandle? {
        present(controller, edge, inset, 0, isStatic, animation, control) { [weak control] in
            guard let control else { return nil }
            guard let tracking else { return .init(view: control, rect: control.bounds) }
            return control.superview.flatMap { view in tracking().map { .init(view: view, rect: $0) } }
        }
    }

    private static func present(_ controller: LoomScreenHost, _ edge: NSRectEdge?, _ inset: NSPoint, _ hoverDelay: Double, _ isStatic: Bool, _ animation: Animation, _ control: LoomPresentationHost?, anchor: @escaping () -> InteractionContentAnchor.Region?) -> LoomPopoverHandle? {
        guard let region = anchor(), let window = region.view.window as? HandlerWindow, !window.inLiveSwiping, !window.hasSheet,
              !region.view.isHiddenOrHasHiddenAncestor, region.view.exposedBounds.intersects(region.rect) else { return nil }
        if let current = controller.popover {
            if current.isShown { current.place() }
            return current
        }
        open.first { $0.closing === controller }?.finishClose()
        window.guardNavigationSwipe { has(in: $0) || LoomMenuPresenter.isShown }
        LoomView.protectOpeningPress(in: window)
        let handle = LoomPopoverHandle(controller, window, control, anchor, region)
        open.append(handle)
        controller.dismissPopover = { [weak handle] in handle?.close() }
        handle.place = { [weak handle] in handle?.show(edge: edge, inset: inset, hover: hoverDelay > 0, isStatic: isStatic, animation: animation) }
        if let screen = controller as? LoomScreenController, let slot = screen.popoverHeightSlot {
            screen.observe(slot) { [weak handle] _ in if handle?.isShown == true { handle?.place() } }
        }
        controller.loadViewIfNeeded(.zero)
        controller.viewWillAppear(true)
        var ready = controller.ready.get() |> filter { $0 } |> take(1)
        if hoverDelay > 0 { ready = ready |> delay(hoverDelay, queue: .mainQueue()) }
        handle.ready.set(ready.start(next: { [weak handle] _ in handle?.place() }))
        return handle
    }
}

public final class LoomPopoverHandle {
    fileprivate weak var window: HandlerWindow?
    fileprivate weak var control: LoomPresentationHost?
    public private(set) var controller: LoomScreenHost?
    fileprivate var closing: LoomScreenHost?
    private var surface: PopoverPanel?
    private var maximumHeight: CGFloat = 0, exitDelay: Double = 0.2
    fileprivate let ready = MetaDisposable()
    fileprivate var place: () -> Void = {}
    private let anchor: () -> InteractionContentAnchor.Region?
    private var restoreFocus: (() -> Bool)?
    private var observations: [PlatformObservation] = []
    private var exitCheck: DispatchWorkItem?, hoverOptions: LoomRecord?
    private var themeBinding: LoomChromeTheme?
    public private(set) var isShown = false
    public var isActive: Bool { controller != nil }

    fileprivate init(_ controller: LoomScreenHost, _ window: HandlerWindow, _ control: LoomPresentationHost?, _ anchor: @escaping () -> InteractionContentAnchor.Region?, _ region: InteractionContentAnchor.Region) {
        (self.controller, self.window, self.control, self.anchor) = (controller, window, control, anchor)
        observations = [region.view.observeHostWindow { [weak self] current in
            if current !== self?.window { self?.close(animated: false) }
        }, NotificationCenter.default.observe([PlatformApplicationEvent.windowDidResize, .windowWillClose].map(Platform.current.application.notification), object: window) { [weak self] in self?.close(animated: false) }]
        if let view = region.view as? LoomView {
            let token = view.addScrollObserver(strips: true) { [weak self] _ in if self?.isShown == true { self?.place() } }
            observations.append(PlatformBlockObservation { [weak view] in view?.removeScrollObserver(token) })
        } else if let stop = LoomScreenController.owner(of: region.view)?.observePageScroll({ [weak self] in if self?.isShown == true { self?.place() } }) {
            observations.append(PlatformBlockObservation(stop))
        }
    }

    private var overAnchor: Bool {
        guard let region = anchor(), let window else { return false }
        return region.rect.contains(region.view.convert(window.pointerLocation, from: nil))
    }

    private func containsPointer() -> Bool {
        guard let window, let parent = window.contentHost, let controller else { return false }
        let point = parent.point(window.pointerLocation, fromHost: nil)
        let frame = controller.view.frame
        guard let options = hoverOptions else { return frame.insetBy(dx: -27, dy: -27).contains(point) || overAnchor || LoomAlertsBackend.question(of: controller) != nil }
        if overAnchor { exitDelay = 0; return true }
        let margin = CGFloat(min(27, max(0, options["margin"]?.asDouble ?? 0)))
        let top = CGFloat(min(27, max(0, options["top"]?.asDouble ?? Double(margin))))
        let bottom = CGFloat(min(27, max(0, options["bottom"]?.asDouble ?? Double(margin))))
        let area = CGRect(x: frame.minX - margin, y: frame.minY - (parent.isFlipped ? top : bottom), width: frame.width + 2 * margin, height: frame.height + top + bottom)
        guard area.contains(point) else { return false }
        exitDelay = min(1, max(0, options["delay"]?.asDouble ?? 0.2))
        return true
    }

    fileprivate func show(edge: NSRectEdge?, inset: NSPoint, hover: Bool, isStatic: Bool, animation: LoomPopovers.Animation) {
        if !isShown, case let .record(options)? = (controller as? LoomScreenController)?.boundState("popoverHoverState") {
            (hoverOptions, exitDelay) = (options, 0)
        }
        guard let controller, let window, let parent = window.contentHost, let container = parent as? LoomHost, let source = anchor(), source.view.window === window,
              !source.view.isHiddenOrHasHiddenAncestor, source.view.exposedBounds.intersects(source.rect), isShown || isStatic || (!hover && hoverOptions == nil) || overAnchor else { return close(animated: false) }
        var size = controller.frame.size
        if let screen = controller as? LoomScreenController, let slot = screen.popoverHeightSlot {
            guard let height = screen.slotValue(slot)?.asDouble, height.isFinite, height > 0 else { return close(animated: false) }
            if !isShown { maximumHeight = size.height }
            size.height = min(maximumHeight, CGFloat(height))
        }
        size.width = min(size.width, max(0, parent.bounds.width - 22))
        var point = source.view.point(source.rect.origin, toHost: parent)
        if edge == .maxX { point.x -= size.width }
        let bottom = (parent.isFlipped ? parent.bounds.height - point.y : point.y) - (edge == .maxY || edge == .minX ? size.height : 0)
        let y = round(min(max(5, bottom + inset.y), parent.bounds.height - size.height - 17)) + 7
        point = NSPoint(x: round(min(max(5, point.x + inset.x), max(5, parent.bounds.width - size.width - 17))) + 7, y: parent.isFlipped ? parent.bounds.height - y - size.height : y)
        let frame = NSRect(origin: point, size: size)
        let corner = min(animation == .bottomRight ? 8 : 18, min(size.width, size.height) / 2)
        if isShown { surface?.move(to: frame, corner: corner); return }
        for other in LoomPopovers.open where other !== self && other.window === window && other.isShown && other.controller?.isAutoclosePopover == true { other.close(animated: false) }
        let surface = Hosts.current.popover(controller.view, in: container, frame: frame, corner: corner, background: controller.popoverBackgroundColor)
        self.surface = surface
        themeBinding = LoomChromeTheme { [weak controller, weak surface] theme in
            controller?.applyAppearance(theme)
            if let controller { surface?.tint(controller.popoverBackgroundColor) }
        }
        control?.setAccessibilitySelected(true)
        (isShown, restoreFocus) = (true, window.focusRestorer())
        installHandlers(window, isStatic: isStatic)
        let responder = controller.becomeFirstResponder()
        let finish = { [weak self, weak controller, weak window] (_: Bool) in
            guard let self, self.isShown, let controller else { return }
            controller.viewDidAppear(true)
            if responder == true { _ = window?.makeFirstResponder(controller.firstResponder()) }
        }
        if Platform.current.accessibility.reduceMotion { finish(true) } else { surface.appear(animation, from: source.rect, of: source.view, completion: finish) }
    }

    private func installHandlers(_ window: HandlerWindow, isStatic: Bool) {
        window.set(.Escape, nil, with: self, priority: .modal) { [weak self] _ in if self?.controller?.escapeKeyAction() == .rejected { self?.close() }; return .invoked }
        window.set(responder: { [weak self] in self?.controller?.firstResponder() }, with: self, priority: .high, ignoreKeys: [.Return, .Delete])
        for event in [PlatformEventKind.mouseDown, .mouseUp, .scroll] {
            window.set(event, with: self, priority: .high) { [weak self] input in
                guard let self else { return .invokeNext }
                if !self.containsPointer() {
                    defer { self.close() }
#if !os(macOS) || LOOM_PORTABLE
                    if event == .mouseDown { self.swallowRestOfPress(input) }
                    if event != .scroll { return .invoked }
#endif
                    return .invokeNext
                }
                return event == .mouseDown ? .rejected : .invokeNext
            }
        }
        if !isStatic { window.set(.mouseMoved, with: self, priority: .high) { [weak self] _ in self?.checkExit(); return .invokeNext } }
    }

#if !os(macOS) || LOOM_PORTABLE
    private static var swallowPress: LoomEventMonitor? { didSet { oldValue?.cancel() } }

    private func swallowRestOfPress(_ event: PlatformInputEvent) {
        Self.swallowPress = nil
        guard let began = event.loomEvent else { return }
        let kinds: [LoomEventKind: [LoomEventKind]] = [.primaryDown: [.primaryDown, .primaryDragged, .primaryUp], .secondaryDown: [.secondaryDown, .secondaryDragged, .secondaryUp],
                                                      .otherDown: [.otherDown, .otherDragged, .otherUp]]
        guard let own = kinds[began.eventKind] else { return }
        let monitor = LoomPortableInput.shared.monitor(Set(kinds.values.joined())) { next in
            let same = own.contains(next.eventKind)
            let drag = [.primaryDragged, .secondaryDragged, .otherDragged].contains(next.eventKind)
            if same && !drag { Self.swallowPress = nil }
            return same && (drag || [.primaryUp, .secondaryUp, .otherUp].contains(next.eventKind))
        }
        Self.swallowPress = monitor
    }
#endif

    private func checkExit() {
        if containsPointer() { exitCheck?.cancel(); exitCheck = nil }
        else if exitCheck == nil {
            let check = DispatchWorkItem { [weak self] in
                guard let self, self.isShown else { return }
                self.exitCheck = nil
                if self.containsPointer() { return }
                if Platform.current.input.pressedMouseButtons & 1 == 0 && !LoomMenuPresenter.isShown { self.close() }
                else { self.exitDelay = max(0.2, self.exitDelay); self.checkExit() }
            }
            exitCheck = check
            DispatchQueue.main.asyncAfter(deadline: .now() + exitDelay, execute: check)
        }
    }

    public func close(animated: Bool = true, givingBack: Bool = true) {
        guard let controller else { return }
        let holds = givingBack && window.map { $0.hasFocus(in: controller.view) || $0.contentHost.map($0.hasFocus) != true } == true
        self.controller = nil
        let fade = animated && isShown && !Platform.current.accessibility.reduceMotion
        isShown = false
        ready.dispose()
        themeBinding = nil
        exitCheck?.cancel()
        observations = []
        window?.removeAllHandlers(for: self)
        closing = controller
        control?.setAccessibilitySelected(false)
        controller.dismissPopover = nil
        controller.viewWillDisappear(fade)
        if holds, let window, !(restoreFocus?() == true && window.contentHost.map(window.hasFocus) == true) { window.refocus() }
        if fade, let surface { surface.fade { [weak self] in self?.finishClose() } } else { finishClose(animated: false) }
    }

    fileprivate func finishClose(animated: Bool = true) {
        guard let controller = closing else { return }
        closing = nil
        LoomPopovers.open.removeAll { $0 === self }
        surface?.remove()
        surface = nil
        controller.viewDidDisappear(animated)
        controller.didRemovedFromStack()
    }
}
