import AppKit
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors

public enum LoomTooltip {
    static let screenId = "app.tooltip"
    static let canvas = NSSize(width: 1000, height: 1000)

    #if DEBUG
    public static var onShow: ((InteractionContentAnchor.Region, String, LoomTextAlignment) -> Void)?
    private static var document: Document? { try? LoomScreenSource.bundled(id: screenId, bundle: .module).developmentDocument() }
    #else
    private static let document: Document? = try? LoomScreenSource.bundled(id: screenId, bundle: .module).bundledDocument()
    #endif
    private static let active = NSMapTable<Window, TooltipSession>.weakToWeakObjects()

    public static func install() {
        #if !DEBUG
        LoomScreenSource.bundled(id: screenId, bundle: .module).prepareDocumentOffMain { _ = document }
        #endif
    }

    public static func show(at region: InteractionContentAnchor.Region, text: String, markdown: Bool = false, openLink: @escaping (Any) -> Void = { _ in }, button: (String, () -> Void)? = nil, maxWidth: CGFloat = 350, pointsAtMouse: Bool = false, offset: NSPoint = .zero, timeout: Double = 3, updateText: (@escaping (String) -> Bool) -> Void = { _ in }, alignment: LoomTextAlignment = .center) {
        #if DEBUG
        if let onShow { return onShow(region, text, alignment) }
        #endif
        let anchor = region.view
        guard let window = anchor.window as? Window, let content = window.contentView else { return }
        let existing = active.object(forKey: window)
        let (tooltip, loom): (TooltipSession, LoomView)
        if let existing, let current = existing.loom, current.superview === content {
            (tooltip, loom) = (existing, current)
        } else {
            guard let fresh = makeView() else { return }
            (tooltip, loom) = (TooltipSession(loom: fresh), fresh)
            active.setObject(tooltip, forKey: window)
        }
        let unparks = tooltip.isParked
        let reused = tooltip === existing && !tooltip.isClosing && !unparks
        tooltip.isParked = false
        tooltip.cancelClosing()
        (tooltip.button, tooltip.openLink, tooltip.pointsAtMouse, tooltip.offset) = (button?.1, openLink, pointsAtMouse, offset.y)
        tooltip.generation &+= 1
        let generation = tooltip.generation
        tooltip.windowObservation = anchor.observe(\.window, options: .new) { [weak tooltip] anchor, _ in if anchor.window == nil { tooltip?.close(animated: true) } }
        for (slot, value) in [
            ("reduced", Value.bool(Platform.current.accessibility.reduceMotion)), ("text", .string(text)), ("spans", .null),
            ("markdown", .bool(markdown)), ("button", .string(button?.0 ?? "")), ("maxWidth", .double(Double(maxWidth))),
            ("align", .string(alignment == .leading ? "left" : alignment == .trailing ? "right" : "center")),
        ] { loom.runtime.set(slot, value) }
        if loom.superview !== content { content.addSubview(loom) }
        else if unparks, content.subviews.last !== loom { content.addSubview(loom, positioned: .above, relativeTo: nil) }
        tooltip.anchorRect = { [weak anchor, rect = region.rect] in anchor.flatMap { view in view.window.map { ($0, view.convert(rect, to: nil)) } } }
        tooltip.place(animated: reused)
        if unparks { loom.isHidden = false }
        if !reused { loom.runtime.set("shown", .bool(true)); loom.updateNow() }
        updateText { [weak tooltip] text in
            guard let tooltip, tooltip.generation == generation, let loom = tooltip.loom, loom.superview != nil, !tooltip.isClosing, !tooltip.isParked else { return false }
            loom.runtime.set("text", .string(text))
            tooltip.place(animated: false)
            return true
        }
        tooltip.watch(window: window, reused: reused)
        tooltip.timeout.set((Signal<Never, NoError>.complete() |> delay(timeout, queue: .mainQueue())).start(completed: { [weak tooltip] in tooltip?.close(animated: true) }))
    }

    fileprivate static func context(_ theme: TelegramPresentationTheme) -> LoomUIContext? {
        (InputDataUIHooks.shared.loomEnvironment(theme)?.refreshTheme()).map { LoomSkinHost.style?(screenId, $0, .bundled) ?? $0 }
    }

    private static func makeView() -> LoomView? {
        guard let document, let context = context(theme) else { return nil }
        let loom = LoomView(document: document, context: context, initialState: [:], frame: NSRect(origin: .zero, size: canvas), trust: .app)
        loom.backgroundToken = "clear"
        loom.layer?.masksToBounds = false
        loom.acceptsFocus = false
        loom.structuralAnimation = 0
        return loom
    }
}

private final class TooltipSession: NSObject {
    weak var loom: LoomView?
    private let themeBinding: LoomChromeTheme
    let timeout = MetaDisposable()
    var generation = 0
    var button: (() -> Void)?
    var openLink: ((Any) -> Void)?
    var pointsAtMouse = false
    var offset: CGFloat = 0
    var anchorRect: (() -> (NSWindow, NSRect)?)?
    var isClosing: Bool { closing != nil }
    var isParked = false
    private var closing: DispatchWorkItem?
    var windowObservation: NSKeyValueObservation?
    private var removesOnMouseUp = true
    private weak var handlersWindow: Window?

    init(loom: LoomView) {
        self.loom = loom
        themeBinding = LoomChromeTheme { [weak loom] theme in
            if let context = LoomTooltip.context(theme) { loom?.update(theme: context) }
        }
        super.init()
        loom.onEmit = { [self] name, args in
            if name == "button" { button?() }
            if name == "link", let target = args.first?.asString, target.utf8.count <= 2048 { openLink?(target) }
        }
    }

    deinit { timeout.dispose() }

    func place(animated: Bool) {
        guard let loom, let content = loom.superview, let (window, target) = anchorRect?() else { return }
        loom.setFrameSize(LoomTooltip.canvas)
        let natural = LoomMenuLayout.naturalSize(loom)
        let size = NSSize(width: ceil(natural.width), height: ceil(natural.height))
        let pointer = pointsAtMouse ? window.mouseLocationOutsideOfEventStream.x : target.midX
        _ = loom.runtime.handle("place", [.record(LoomRecord([
            "midX": .double(Double(target.midX)), "maxY": .double(Double(target.maxY)), "offset": .double(Double(offset)),
            "pointer": .double(Double(pointer)), "windowWidth": .double(Double(window.frame.width)), "scale": .double(Double(System.backingScale)),
        ])), .double(Double(size.width))])
        guard case let .record(placement)? = loom.runtime.value(of: "placement") else { return }
        let frame = content.convert(NSRect(x: placement["x"]?.asDouble ?? 0, y: placement["y"]?.asDouble ?? 0, width: size.width, height: size.height), from: nil)
        loom.setFrameSize(size)
        loom.updateNow()
        let duration = placement["duration"]?.asDouble ?? 0
        if animated, duration > 0 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = LoomDrawerMotion.named(placement["curve"]?.asString).enter
                loom.animator().frame = frame
            }
        } else {
            loom.frame = frame
        }
    }

    func watch(window: Window, reused: Bool) {
        removesOnMouseUp = reused ? false : (Platform.current.input.pressedMouseButtons & 1) == 0
        handlersWindow?.removeAllHandlers(for: self)
        handlersWindow = window
        window.set(mouseHandler: { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.removesOnMouseUp { self.close(animated: true) }
                self.removesOnMouseUp = true
            }
            return .rejected
        }, with: self, for: .mouseUp, priority: .supreme)
        window.set(mouseHandler: { [weak self] _ in self?.close(animated: false); return .rejected }, with: self, for: .scroll, priority: .supreme)
        window.set(handler: { [weak self] _ in self?.close(animated: false); return .rejected }, with: self, for: .All, priority: .supreme)
    }

    func cancelClosing() { closing?.cancel(); closing = nil }

    func close(animated: Bool) {
        guard let loom, loom.superview != nil, !isClosing, !isParked else { return }
        timeout.set(nil)
        windowObservation = nil
        handlersWindow?.removeAllHandlers(for: self)
        handlersWindow = nil
        guard animated else { return finish() }
        let work = DispatchWorkItem { [weak self] in self?.finish() }
        closing = work
        loom.runtime.set("shown", .bool(false))
        loom.updateNow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func finish() {
        closing = nil
        guard let loom else { return }
        (button, openLink, anchorRect) = (nil, nil, nil)
        #if DEBUG
        loom.removeFromSuperview()
        loom.onEmit = nil
        #else
        loom.isHidden = true
        isParked = true
        #endif
        loom.runtime.set("shown", .bool(false))
        loom.updateNow()
    }
}
