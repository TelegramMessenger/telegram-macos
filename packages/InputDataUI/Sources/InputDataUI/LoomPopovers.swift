import Foundation; import PlatformServices
import LoomUI
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import SwiftSignalKit

public extension LoomScreenHost {
    var popover: LoomPopoverHandle? { LoomPopovers.open.first { $0.controller === self } }
}

public enum LoomPopovers {
    public typealias Animation = PopoverSurface.Motion
    fileprivate static var open: [LoomPopoverHandle] = []

    public static func active(for control: LoomPresentationHost) -> LoomPopoverHandle? { open.first { $0.control === control && $0.isActive } }
    public static func has(in window: PlatformWindow) -> Bool { (window as? Window)?.sheets.isEmpty == false || open.contains { $0.window === window && $0.isShown } }

    public static func closeAll(in window: PlatformWindow) {
        (window as? Window)?.sheets.forEach { $0.orderOut(nil) }
        open.filter { $0.window === window }.forEach { $0.close() }
    }

    @discardableResult
    public static func show(_ controller: LoomScreenHost, in loom: LoomView, element id: String, edge: NSRectEdge? = nil, inset: NSPoint = .zero, hoverDelay: Double = 0, isStatic: Bool = false, animation: Animation = .classic, closeOnMouseExit: Bool = true) -> LoomPopoverHandle? {
        show(controller, in: loom, rect: { [weak loom] in loom.flatMap { view in view.element(id: id).map { view.rect(of: $0) } } }, edge: edge, inset: inset, hoverDelay: hoverDelay, isStatic: isStatic, animation: animation, closeOnMouseExit: closeOnMouseExit)
    }

    @discardableResult
    public static func show(_ controller: LoomScreenHost, in loom: LoomView, rect: @escaping () -> NSRect?, edge: NSRectEdge? = nil, inset: NSPoint = .zero, hoverDelay: Double = 0, isStatic: Bool = false, animation: Animation = .classic, closeOnMouseExit: Bool = true) -> LoomPopoverHandle? {
        present(controller, edge, inset, hoverDelay, isStatic || !closeOnMouseExit, animation, nil) { [weak loom] in
            loom.flatMap { view in rect().map { .init(view: view, rect: $0) } }
        }
    }

    @discardableResult
    public static func show(_ controller: LoomScreenHost, for control: LoomPresentationHost, edge: NSRectEdge? = nil, inset: NSPoint = .zero, isStatic: Bool = false, animation: Animation = .classic) -> LoomPopoverHandle? {
        present(controller, edge, inset, 0, isStatic, animation, control) { [weak control] in control.map { .init(view: $0, rect: $0.bounds) } }
    }

    private static func present(_ controller: LoomScreenHost, _ edge: NSRectEdge?, _ inset: NSPoint, _ hoverDelay: Double, _ isStatic: Bool, _ animation: Animation, _ control: LoomPresentationHost?, anchor: @escaping () -> InteractionContentAnchor.Region?) -> LoomPopoverHandle? {
        guard let region = anchor(), let window = region.view.window as? Window, !window.inLiveSwiping, window.sheets.isEmpty,
              !region.view.isHiddenOrHasHiddenAncestor, region.view.visibleRect.intersects(region.rect) else { return nil }
        if let current = controller.popover { return current }
        open.first { $0.closing === controller }?.finishClose()
        window.blocksNavigationSwipe = { has(in: $0) || LoomMenuPresenter.isShown }
        LoomView.protectOpeningPress(in: window)
        let handle = LoomPopoverHandle(controller, window, control, anchor, region)
        open.append(handle)
        controller.dismissPopover = { [weak handle] in handle?.close() }
        let layout: () -> Void = { [weak handle] in handle?.show(edge: edge, inset: inset, hover: hoverDelay > 0, isStatic: isStatic, animation: animation) }
        if let screen = controller as? LoomScreenController, let slot = screen.popoverHeightSlot {
            screen.observe(slot) { [weak handle] _ in if handle?.isShown == true { layout() } }
        }
        controller.loadViewIfNeeded(.zero)
        controller.viewWillAppear(true)
        var ready = controller.ready.get() |> filter { $0 } |> take(1)
        if hoverDelay > 0 { ready = ready |> delay(hoverDelay, queue: .mainQueue()) }
        handle.ready.set(ready.start(next: { _ in layout() }))
        return handle
    }
}

public final class LoomPopoverHandle: NSObject {
    fileprivate weak var window: Window?
    fileprivate weak var control: LoomPresentationHost?
    public private(set) var controller: LoomScreenHost?
    fileprivate var closing: LoomScreenHost?
    private var surface: PopoverSurface?
    private var maximumHeight: CGFloat = 0, exitDelay: Double = 0.2
    fileprivate let ready = MetaDisposable()
    private let anchor: () -> InteractionContentAnchor.Region?
    private var observation: NSKeyValueObservation?
    private var exitCheck: DispatchWorkItem?, hoverOptions: LoomRecord?
    private var themeBinding: LoomChromeTheme?
    public private(set) var isShown = false
    public var isActive: Bool { controller != nil }

    fileprivate init(_ controller: LoomScreenHost, _ window: Window, _ control: LoomPresentationHost?, _ anchor: @escaping () -> InteractionContentAnchor.Region?, _ region: InteractionContentAnchor.Region) {
        (self.controller, self.window, self.control, self.anchor) = (controller, window, control, anchor)
        super.init()
        observation = region.view.observe(\.window, options: .new) { [weak self] view, _ in
            if view.window !== self?.window { self?.close(animated: false) }
        }
        for name in [PlatformApplicationEvent.windowDidResize, .windowWillClose].map(Platform.current.application.notification) {
            NotificationCenter.default.addObserver(self, selector: #selector(windowChanged), name: name, object: window)
        }
    }

    @objc private func windowChanged() { close(animated: false) }

    private var overAnchor: Bool {
        guard let region = anchor(), let window else { return false }
        return region.rect.contains(region.view.convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private func containsPointer() -> Bool {
        guard let window, let parent = window.contentView, let controller else { return false }
        let point = parent.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let frame = controller.view.frame
        guard let options = hoverOptions else { return frame.insetBy(dx: -27, dy: -27).contains(point) || overAnchor }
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
        guard let controller, let window, let parent = window.contentView, let source = anchor(), source.view.window === window,
              !source.view.isHiddenOrHasHiddenAncestor, source.view.visibleRect.intersects(source.rect), isShown || isStatic || (!hover && hoverOptions == nil) || overAnchor else { return close(animated: false) }
        var size = controller.frame.size
        if let screen = controller as? LoomScreenController, let slot = screen.popoverHeightSlot {
            guard let height = screen.loomView?.runtime.value(of: slot)?.asDouble, height.isFinite, height > 0 else { return close(animated: false) }
            if !isShown { maximumHeight = size.height }
            size.height = min(maximumHeight, CGFloat(height))
        }
        var point = source.view.convert(source.rect.origin, to: parent)
        if edge == .maxX { point.x -= size.width }
        if edge == .maxY || edge == .minX { point.y += parent.isFlipped ? source.rect.height : -size.height }
        point = NSPoint(x: round(min(max(5, point.x + inset.x), parent.bounds.width - size.width - 17)) + 7,
                        y: round(min(max(5, point.y + inset.y), parent.bounds.height - size.height - 17)) + 7)
        let view = controller.view
        let frame = NSRect(origin: point, size: size)
        let corner = min(animation == .bottomRight ? 8 : 18, min(size.width, size.height) / 2)
        if isShown { surface?.move(to: frame, corner: corner); return }
        for other in LoomPopovers.open where other !== self && other.window === window && other.isShown && other.controller?.isAutoclosePopover == true { other.close(animated: false) }
        let surface = PopoverSurface(view, in: parent, frame: frame, corner: corner, background: controller.popoverBackgroundColor)
        self.surface = surface
        themeBinding = LoomChromeTheme { [weak controller, weak surface] theme in
            controller?.updateLocalizationAndTheme(theme: theme)
            if let controller { surface?.tint(controller.popoverBackgroundColor) }
        }
        control?.setAccessibilitySelected(true)
        isShown = true
        installHandlers(window, isStatic: isStatic)
        let responder = controller.becomeFirstResponder()
        let finish = { [weak self, weak controller, weak window] (_: Bool) in
            guard let self, self.isShown, let controller else { return }
            controller.viewDidAppear(true)
            if let responder { _ = window?.makeFirstResponder(responder ? controller.firstResponder() : nil) }
        }
        if Platform.current.accessibility.reduceMotion { finish(true) } else { surface.appear(animation, from: source.rect, of: source.view, completion: finish) }
    }

    private func installHandlers(_ window: Window, isStatic: Bool) {
        window.set(escape: { [weak self] _ in if self?.controller?.escapeKeyAction() == .rejected { self?.close() }; return .invoked }, with: self, priority: .modal)
        window.set(responder: { [weak self] in self?.controller?.firstResponder() }, with: self, priority: .high, ignoreKeys: [.Return, .Delete])
        for event in [PlatformEventKind.mouseDown, .mouseUp, .scroll] {
            window.set(mouseHandler: { [weak self] _ in
                guard let self else { return .invokeNext }
                if !self.containsPointer() { self.close() } else if event == .mouseDown { return .rejected }
                return .invokeNext
            }, with: self, for: event, priority: .high)
        }
        if !isStatic { window.set(mouseHandler: { [weak self] _ in self?.checkExit(); return .invokeNext }, with: self, for: .mouseMoved, priority: .high) }
    }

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

    public func close(animated: Bool = true) {
        guard let controller else { return }
        self.controller = nil
        let fade = animated && isShown && !Platform.current.accessibility.reduceMotion
        isShown = false
        ready.dispose()
        themeBinding = nil
        exitCheck?.cancel()
        observation = nil
        NotificationCenter.default.removeObserver(self)
        window?.removeAllHandlers(for: self)
        window?.remove(object: self, for: .All)
        closing = controller
        control?.setAccessibilitySelected(false)
        controller.dismissPopover = nil
        controller.viewWillDisappear(fade)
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
