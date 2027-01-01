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
    public static func show(_ controller: LoomScreenHost, in loom: any LoomPageView, element id: String, edge: NSRectEdge? = nil, inset: NSPoint = .zero, hoverDelay: Double = 0, isStatic: Bool = false, animation: Animation = .classic) -> LoomPopoverHandle? {
        guard let location = loom.popoverLocation(id) else { return nil }
        return show(controller, in: loom, rect: location, edge: edge, inset: inset, hoverDelay: hoverDelay, isStatic: isStatic, animation: animation)
    }

    @discardableResult
    public static func show(_ controller: LoomScreenHost, in loom: any LoomPageView, rect: @escaping () -> NSRect?, edge: NSRectEdge? = nil, inset: NSPoint = .zero, hoverDelay: Double = 0, isStatic: Bool = false, animation: Animation = .classic) -> LoomPopoverHandle? {
        present(controller, edge, inset, hoverDelay, isStatic, animation, nil) { [weak loom] in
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
    private let rules = LoomPopoverRules()
    fileprivate let ready = MetaDisposable()
    fileprivate var place: () -> Void = {}
    private let anchor: () -> InteractionContentAnchor.Region?
    private var restoreFocus: (() -> Bool)?
    private var observations: [PlatformObservation] = []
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

    private var pointer: Value { window.flatMap { window in window.contentHost.map { Self.numbers($0.point(window.pointerLocation, fromHost: nil)) } } ?? .null }
    private var hasQuestion: Value { .bool(controller.map { LoomQuestion.open(for: $0) != nil } == true) }
    private func holdsPointer() -> Bool { rules.tell([.string("holds"), pointer, hasQuestion]) == [1] }
    private static func numbers(_ point: CGPoint) -> Value { .list([.double(point.x), .double(point.y)]) }
    private static func numbers(_ size: CGSize) -> Value { .list([.double(size.width), .double(size.height)]) }

    fileprivate func show(edge: NSRectEdge?, inset: NSPoint, hover: Bool, isStatic: Bool, animation: LoomPopovers.Animation) {
        guard let controller, let window, let parent = window.contentHost, let container = parent as? LoomHost, let source = anchor(), source.view.window === window,
              !source.view.isHiddenOrHasHiddenAncestor, source.view.exposedBounds.intersects(source.rect) else { return close(animated: false) }
        let screen = controller as? LoomScreenController, spot = source.view.rect(source.rect, toHost: parent)
        let height = screen?.popoverHeightSlot.map { screen?.slotValue($0) ?? .bool(false) } ?? .null
        let sides: [Bool] = [!parent.isFlipped, source.view.isFlipped, edge == .maxX, edge == .maxY || edge == .minX, hover, isStatic]
        let place = rules.tell([.string("place"), Self.numbers(controller.frame.size), height, Self.numbers(parent.bounds.size), .list([spot.minX, spot.minY, spot.width, spot.height].map { .double($0) }),
                                .list(sides.map(Value.bool)), Self.numbers(inset), .int(animation == .bottomRight ? 8 : 18), screen?.boundState("popoverHoverState") ?? .null, pointer])
        guard place.count == 5 else { return close(animated: false) }
        let frame = NSRect(x: place[0], y: place[1], width: place[2], height: place[3]), corner = CGFloat(place[4])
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
                if !self.holdsPointer() {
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
        if !isStatic { window.set(.mouseMoved, with: self, priority: .high) { [weak self] _ in self?.followPointer(); return .invokeNext } }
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

    private func followPointer() {
        let busy = Platform.current.input.pressedMouseButtons & 1 != 0 || LoomMenuPresenter.isShown
        guard isShown, let wait = rules.tell([.string("pointer"), pointer, hasQuestion, .bool(busy), .double(ProcessInfo.processInfo.systemUptime)]).first else { return }
        if wait < 0 { close() } else { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.followPointer() } }
    }

    public func close(animated: Bool = true, givingBack: Bool = true) {
        guard let controller else { return }
        let focused = [givingBack, window?.hasFocus(in: controller.view) == true, window.flatMap { $0.contentHost.map($0.hasFocus) } == true]
        let givesBack = rules.tell([.string("focus")] + focused.map(Value.bool)) == [1]
        self.controller = nil
        let fade = animated && isShown && !Platform.current.accessibility.reduceMotion
        isShown = false
        ready.dispose()
        themeBinding = nil
        observations = []
        window?.removeAllHandlers(for: self)
        closing = controller
        control?.setAccessibilitySelected(false)
        controller.dismissPopover = nil
        controller.viewWillDisappear(fade)
        if givesBack, let window, !(restoreFocus?() == true && window.contentHost.map(window.hasFocus) == true) { window.refocus() }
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
