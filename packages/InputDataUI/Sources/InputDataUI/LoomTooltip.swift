import Foundation
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import PlatformServices; import FoundationUtils; import Colors

public enum LoomTooltip {
    static let screenId = "app.tooltip"
    static let canvas = NSSize(width: 1000, height: 1000)

    #if DEBUG
    public static var onShow: ((InteractionContentAnchor.Region, String, LoomTextAlignment) -> Void)?
    private static var document: Document? { try? LoomScreenSource.bundled(id: screenId, bundle: .module).developmentDocument() }
    #else
    private static let document: Document? = try? LoomScreenSource.bundled(id: screenId, bundle: .module).bundledDocument()
    #endif
    private static let active = NSMapTable<AnyObject, TooltipSession>.weakToWeakObjects()
    private static var vacated: VacatedArea?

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
        guard let window = anchor.window as? HandlerWindow, let content = anchor.window?.contentView else { return }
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
        tooltip.windowObservation = anchor.observeHostWindow { [weak tooltip] window in if window == nil { tooltip?.close(animated: true) } }
        for (slot, value) in [
            ("reduced", Value.bool(Platform.current.accessibility.reduceMotion)), ("text", .string(text)), ("spans", .null),
            ("markdown", .bool(markdown)), ("button", .string(button?.0 ?? "")), ("maxWidth", .double(Double(maxWidth))),
            ("align", .string(alignment == .leading ? "left" : alignment == .trailing ? "right" : "center")),
        ] { loom.runtime.set(slot, value) }
        if loom.superview !== content { content.addSubview(loom) }
        else if unparks, content.subviews.last !== loom { content.addSubview(loom, positioned: .above, relativeTo: nil) }
        tooltip.anchorRect = { [weak anchor, weak content, rect = region.rect] in anchor.flatMap { view in (view.window as? HandlerWindow).map { ($0, view.convert(rect, to: content)) } } }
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

    static func follows(hovering: Bool, at region: InteractionContentAnchor.Region) -> Bool {
        guard let window = region.view.window as? HandlerWindow else { return hovering }
        if hovering { return vacated?.holdsPointer(of: window) != true }
        let area = region.view.convert(region.rect, to: nil)
        if area.contains(window.pointerLocation) {
            vacated = VacatedArea(area, in: window) { vacated = nil }
            active.object(forKey: window)?.close(animated: true)
        }
        return false
    }

    fileprivate static func context(_ theme: TelegramPresentationTheme) -> LoomUIContext? {
        (InputDataUIHooks.shared.loomEnvironment(theme)?.refreshTheme()).map { LoomSkinHost.style?(screenId, $0, .bundled) ?? $0 }
    }

    private static func makeView() -> LoomView? {
        guard let document, let context = context(theme) else { return nil }
        let loom = LoomView(document: document, context: context, initialState: [:], frame: NSRect(origin: .zero, size: canvas), trust: .app)
        loom.backgroundToken = "clear"
        loom.clipsContent(false)
        loom.acceptsFocus = false
        loom.structuralAnimation = 0
        return loom
    }
}

private final class VacatedArea {
    private let area: NSRect
    private weak var window: HandlerWindow?

    init(_ area: NSRect, in window: HandlerWindow, left: @escaping () -> Void) {
        (self.area, self.window) = (area, window)
        for kind: PlatformEventKind in [.mouseMoved, .mouseDragged] {
            window.set(kind, with: self, priority: .supreme) { event in
                if !area.contains(event.locationInWindow) { left() }
                return .rejected
            }
        }
    }

    func holdsPointer(of window: HandlerWindow) -> Bool { self.window === window && area.contains(window.pointerLocation) }
}

private final class TooltipSession {
    weak var loom: LoomView?
    private let themeBinding: LoomChromeTheme
    let timeout = MetaDisposable()
    var generation = 0
    var button: (() -> Void)?
    var openLink: ((Any) -> Void)?
    var pointsAtMouse = false
    var offset: CGFloat = 0
    var anchorRect: (() -> (HandlerWindow, NSRect)?)?
    var isClosing: Bool { closing != nil }
    var isParked = false
    private var closing: DispatchWorkItem?
    var windowObservation: PlatformObservation?
    private var removesOnMouseUp = true
    private weak var handlersWindow: HandlerWindow?

    init(loom: LoomView) {
        self.loom = loom
        themeBinding = LoomChromeTheme { [weak loom] theme in
            if let context = LoomTooltip.context(theme) { loom?.update(theme: context) }
        }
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
        let pointer = pointsAtMouse ? window.pointerLocation.x : target.midX
        _ = loom.runtime.handle("place", [.record(LoomRecord([
            "midX": .double(Double(target.midX)), "maxY": .double(Double(content.isFlipped ? -target.minY : target.maxY)), "offset": .double(Double(offset)),
            "pointer": .double(Double(pointer)), "windowWidth": .double(Double(window.frame.width)), "scale": .double(Double(System.backingScale)),
        ])), .double(Double(size.width))])
        guard case let .record(placement)? = loom.runtime.value(of: "placement") else { return }
        let y = placement["y"]?.asDouble ?? 0
        let frame = NSRect(x: placement["x"]?.asDouble ?? 0, y: content.isFlipped ? -y - size.height : y, width: size.width, height: size.height)
        loom.setFrameSize(size)
        loom.updateNow()
        let duration = placement["duration"]?.asDouble ?? 0
        LoomDrawerMotion.named(placement["curve"]?.asString, milliseconds: animated ? duration * 1000 : 0).move(loom, to: frame)
    }

    func watch(window: HandlerWindow, reused: Bool) {
        removesOnMouseUp = reused ? false : (Platform.current.input.pressedMouseButtons & 1) == 0
        handlersWindow?.removeAllHandlers(for: self)
        handlersWindow = window
        window.set(.mouseUp, with: self, priority: .supreme) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.removesOnMouseUp { self.close(animated: true) }
                self.removesOnMouseUp = true
            }
            return .rejected
        }
        window.set(.scroll, with: self, priority: .supreme) { [weak self] _ in self?.close(animated: false); return .rejected }
        window.set(.All, nil, with: self, priority: .supreme) { [weak self] _ in self?.close(animated: false); return .rejected }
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
