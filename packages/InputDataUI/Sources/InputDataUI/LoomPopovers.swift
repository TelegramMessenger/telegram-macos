import Foundation; import PlatformServices
import LoomUI
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import SwiftSignalKit

public extension LoomScreenHost {
    var popover: LoomPopoverHandle? { LoomPopovers.open.first { $0.controller === self } }
}

public enum LoomPopovers {
    public enum Animation { case classic, reveal, bottomRight }
    fileprivate static var open: [LoomPopoverHandle] = []

    public static func active(for control: LoomPresentationHost) -> LoomPopoverHandle? { open.first { $0.control === control && $0.isActive } }
    public static func has(in window: Window) -> Bool { !window.sheets.isEmpty || open.contains { $0.window === window && $0.isShown } }

    public static func closeAll(in window: Window) {
        window.sheets.forEach { $0.orderOut(nil) }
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
    private var shadow: LoomMenuShadowLayer?
    private var maximumHeight: CGFloat = 0, exitDelay: Double = 0.2
    fileprivate let ready = MetaDisposable()
    private let anchor: () -> InteractionContentAnchor.Region?
    private var observation: NSKeyValueObservation?
    private var exitCheck: DispatchWorkItem?, hoverOptions: LoomRecord?
    private var restore: (() -> Void)?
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
        let shape = CGPath(roundedRect: frame, cornerWidth: corner, cornerHeight: corner, transform: nil)
        if isShown {
            view.frame = frame
            view.layer?.cornerRadius = corner
            shadow?.update(shape: shape, in: frame)
            return
        }
        for other in LoomPopovers.open where other !== self && other.window === window && other.isShown && other.controller?.isAutoclosePopover == true { other.close(animated: false) }
        let (oldFrame, autoresizing) = (view.frame, view.autoresizingMask)
        Platform.current.compositor.begin(animated: false); defer { Platform.current.compositor.commit() }
        view.autoresizingMask = []; view.frame = frame
        parent.addSubview(view)
        let layer = view.layer
        let (radius, clips, background) = (layer?.cornerRadius ?? 0, layer?.masksToBounds ?? false, layer?.backgroundColor)
        layer?.cornerRadius = corner; layer?.masksToBounds = true
        let tinted = background == nil || background?.alpha == 0
        if tinted { layer?.backgroundColor = controller.popoverBackgroundColor }
        themeBinding = LoomChromeTheme { [weak controller, weak layer] theme in
            controller?.updateLocalizationAndTheme(theme: theme)
            if tinted { layer?.backgroundColor = controller?.popoverBackgroundColor }
        }
        let shadow = LoomMenuShadowLayer(radius: 4, opacity: 0.3)
        self.shadow = shadow
        layer?.superlayer?.insertSublayer(shadow, below: layer)
        shadow.update(shape: shape, in: frame)
        restore = {
            shadow.removeFromSuperlayer(); view.removeFromSuperview()
            layer?.cornerRadius = radius; layer?.masksToBounds = clips; layer?.backgroundColor = background
            view.autoresizingMask = autoresizing; view.frame = oldFrame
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
        guard let layer, !Platform.current.accessibility.reduceMotion else { finish(true); return }
        if animation == .bottomRight {
            let reveal: (Double) -> LoomCurve = { .timed(.bezier(0, 0.55, 0.45, 1), duration: $0, delay: 0) }
            let (w, h) = (size.width * 0.5, size.height * 0.7)
            layer.apply(reveal(0.12), keyPath: "bounds", from: CGRect(x: w, y: 0, width: -w, height: 0), to: CGRect.zero, key: "popoverWidth", additive: true)
            layer.apply(reveal(0.18), keyPath: "bounds", from: CGRect(x: 0, y: layer.isGeometryFlipped ? h : 0, width: 0, height: -h), to: CGRect.zero, key: "popoverBounds", additive: true)
            layer.apply(reveal(0.12), keyPath: "position", from: CGPoint(x: w * (1 - layer.anchorPoint.x), y: 0), to: CGPoint.zero, key: "popoverX", additive: true)
            layer.apply(reveal(0.18), keyPath: "position", from: CGPoint(x: 0, y: h * ((parent.isFlipped ? 1 : 0) - layer.anchorPoint.y)), to: CGPoint.zero, key: "popoverPosition", additive: true)
            layer.apply(reveal(0.06), keyPath: "opacity", from: 0, to: 1, key: "popoverOpacity")
            shadow.apply(reveal(0.2), keyPath: "opacity", from: 0, to: 1, completion: finish)
            return
        }
        let sourceRect = source.view.convert(source.rect, to: parent)
        let spring = LoomCurve.spring(response: animation == .reveal ? 0.25 : 0.4, bounce: 0)
        let fade = LoomCurve.timed(.named("easeOut"), duration: 0.2, delay: 0)
        shadow.apply(fade, keyPath: "opacity", from: 0, to: 1)
        let base = CGPoint(x: frame.minX + size.width * layer.anchorPoint.x, y: frame.minY + size.height * layer.anchorPoint.y)
        if animation == .reveal {
            let anchor = CGPoint(x: sourceRect.minX + sourceRect.width * layer.anchorPoint.x - base.x, y: sourceRect.minY + sourceRect.height * layer.anchorPoint.y - base.y)
            layer.apply(spring, keyPath: "position", from: anchor, to: CGPoint.zero, key: "popoverPosition", additive: true)
            layer.apply(spring, keyPath: "bounds", from: source.view.convert(source.rect, to: view), to: layer.bounds, key: "popoverBounds", completion: finish)
        } else {
            let anchor = CGPoint(x: sourceRect.midX - base.x - size.width * 0.1 * (0.5 - layer.anchorPoint.x), y: sourceRect.midY - base.y - size.height * 0.1 * (0.5 - layer.anchorPoint.y))
            layer.apply(spring, keyPath: "position", from: anchor, to: CGPoint.zero, key: "popoverPosition", additive: true)
            layer.apply(spring, keyPath: "transform.scale", from: 0.1, to: 1, key: "popoverScale")
            shadow.apply(spring, keyPath: "transform.scale", from: 0.1, to: 1)
            shadow.apply(spring, keyPath: "position", from: CGPoint(x: sourceRect.midX - frame.midX, y: sourceRect.midY - frame.midY), to: CGPoint.zero, additive: true)
            layer.apply(fade, keyPath: "opacity", from: 0, to: 1, key: "popoverOpacity", completion: finish)
        }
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
        if fade, let layer = controller.view.layer {
            let curve = LoomCurve.timed(.named("easeOut"), duration: 0.15, delay: 0)
            let opacity = layer.presentation()?.opacity ?? 1
            shadow?.apply(curve, keyPath: "opacity", from: opacity, to: 0, removeOnCompletion: false)
            layer.apply(curve, keyPath: "opacity", from: opacity, to: 0, key: "popoverOpacity", removeOnCompletion: false) { [weak self] _ in self?.finishClose() }
        } else {
            finishClose(animated: false)
        }
    }

    fileprivate func finishClose(animated: Bool = true) {
        guard let controller = closing else { return }
        closing = nil
        LoomPopovers.open.removeAll { $0 === self }
        for key in ["popoverOpacity", "popoverPosition", "popoverScale", "popoverBounds", "popoverX", "popoverWidth"] { controller.view.layer?.removeAnimation(forKey: key) }
        restore?()
        (restore, shadow) = (nil, nil)
        controller.viewDidDisappear(animated)
        controller.didRemovedFromStack()
    }
}
