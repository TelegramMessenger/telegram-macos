import AppKit
import LoomCore
import LoomUI

extension LoomPluginInterface {
    static func overlay(theme: LoomTheme) -> LoomView {
        let overlay = view("plugin.overlay", theme: theme, state: [:], size: .zero)
        overlay.backgroundToken = "clear"
        overlay.acceptsFocus = false
        overlay.passesThroughUnpainted = true
        return overlay
    }
}

public final class LoomPluginSurfaceView {
    static let sampleInterval: TimeInterval = 3
    let root: LoomView
    let content = NSView()
    private(set) lazy var composerHost = LoomPluginInterface.overlay(theme: pluginView.theme)
    public let pluginView: LoomView
    let session: LoomPluginSession
    var onBack: (() -> Void)?
    public private(set) var floatingChrome: LoomPluginFloatingChrome?
    public private(set) var composer: LoomPluginComposer?
    private var laying = false
    private var sampledSlot: (slot: LoomPluginComposerSlot, frame: CGRect, at: TimeInterval, colors: LoomPluginComposerColors)?

    func attachFloatingChrome(_ chrome: LoomPluginFloatingChrome) {
        floatingChrome = chrome
        chrome.host.wantsLayer = true
        root.addSubview(chrome.host, positioned: .above, relativeTo: content)
        session.hostChrome = chrome
        root.needsLayout = true
    }

    func attachComposer(_ composer: LoomPluginComposer) {
        self.composer = composer
        composerHost.wantsLayer = true
        composerHost.layer?.masksToBounds = true
        root.addSubview(composerHost, positioned: .above, relativeTo: content)
        root.addSubview(composer.view)
        composerHost.addSubview(composer.embeddedView)
        composer.onVisibilityChange = { [weak self] in
            guard let self, !self.laying else { return }
            self.root.needsLayout = true
            self.root.layoutSubtreeIfNeeded()
        }
        composer.resync = { [weak self] in self?.syncEmbeddedComposer() }
        composer.onLeave = { [weak self] in self?.composerLeft() }
        let previous = pluginView.onUpdate
        pluginView.onUpdate = { [weak self] metrics in
            previous?(metrics)
            self?.syncEmbeddedComposer()
        }
        syncEmbeddedComposer()
        root.needsLayout = true
    }

    init(session: LoomPluginSession, pluginView: LoomView, root: LoomView) {
        self.session = session
        self.pluginView = pluginView
        self.root = root
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        content.addSubview(pluginView)
        root.addSubview(content)
        root.onEmit = { [weak session] action, _ in
            if action == "close" { session?.cancel() }
        }
        root.claimsHitBeforeSubviews = { [weak root] point in
            guard let root, let chrome = root.element(id: "surfaceChrome") else { return false }
            return root.rect(of: chrome).contains(point)
        }
        root.onHostLayout = { [weak self] in self?.layout() }
        root.onFrameSizeChange = { [weak root] _, _ in root?.needsLayout = true }
        root.onWindowChange = { [weak self] change in
            if case .attachment = change, let self, self.composer != nil { self.session.composerLayoutChanged() }
        }
        root.needsLayout = true
    }

    private func layout() {
        guard !laying else { return }
        laying = true
        defer { laying = false }
        var strip = placeSubviews()
        guard let composer else { return }
        for _ in 0..<3 {
            syncEmbeddedComposer()
            guard composer.isShown != strip else { break }
            strip = placeSubviews()
        }
        session.composerLayoutChanged()
    }

    private func placeSubviews() -> Bool {
        let strip = composer?.isShown == true
        root.runtime.set("strip", .bool(strip))
        root.updateNow()
        composer?.view.frame = root.element(id: "surfaceComposer").map { root.rect(of: $0) } ?? .zero
        content.frame = root.element(id: "surfaceContent").map { root.rect(of: $0) } ?? .zero
        pluginView.frame = content.bounds
        if composer != nil { composerHost.frame = content.frame }
        if let floatingChrome {
            floatingChrome.host.frame = content.frame
            let insets = floatingChrome.layout(width: content.bounds.width, leadingObstruction: trafficLightsEdge())
            session.chromeInsetsChanged(insets)
        }
        return strip
    }

    func trafficLightsEdge() -> CGFloat {
        guard let window = root.window else { return 0 }
        let band = root.convert(NSRect(x: content.frame.minX, y: content.frame.minY,
                                  width: content.frame.width, height: LoomPluginFloatingChrome.band), to: nil)
        var edge: CGFloat = 0
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(kind), !button.isHidden, let superview = button.superview else { continue }
            let frame = superview.convert(button.frame, to: nil)
            guard frame.intersects(band) else { continue }
            edge = max(edge, root.convert(frame, from: nil).maxX - content.frame.minX)
        }
        return edge
    }

    static func composerSlot(in view: LoomView) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { element in
            if found == nil, element.kind == .image, element.style.image.hasPrefix(LoomPluginComposerSlot.prefix) { found = element }
        }
        return found
    }

    static func problem(_ element: Element, frame: CGRect, in view: LoomView, slot: LoomPluginComposerSlot) -> LoomPluginComposerSlotProblem? {
        var node: Element? = element
        while let current = node {
            let style = current.style
            if style.hidden { return .hidden }
            if current !== element, style.opacity < 1 { return .transparent }
            if style.scale != 1 || style.scaleX != 1 || style.scaleY != 1 || style.rotation != 0 ||
                style.offsetX != 0 || style.offsetY != 0 || style.transform != .null { return .transformed }
            if current !== element {
                if current.kind.isScroll || current.kind == .list || current.kind == .hlist || current.isLazy { return .scrolled }
                if style.clip, !view.absoluteFrame(current).insetBy(dx: -0.5, dy: -0.5).contains(frame) { return .clipped }
            }
            node = current.parent
        }
        guard frame.width.isFinite, frame.height.isFinite, frame.width > 0, frame.height > 0 else { return .hidden }
        guard view.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame) else { return .clipped }
        let minimum = slot.minimumSize
        guard frame.width >= minimum.width, frame.height >= minimum.height else { return .tooSmall }
        return nil
    }

    func syncEmbeddedComposer() {
        guard let composer else { return }
        defer { if !laying { session.composerLayoutChanged() } }
        guard let element = Self.composerSlot(in: pluginView), let slot = LoomPluginComposerSlot.parse(element.style.image) else {
            sampledSlot = nil
            composer.updateSlot(nil, frame: .zero, problem: nil, colors: nil)
            composerHost.isHidden = true
            return
        }
        let frame = pluginView.absoluteFrame(element)
        let problem = Self.problem(element, frame: frame, in: pluginView, slot: slot)
        var colors: LoomPluginComposerColors?
        if slot.style == .plain, problem == nil {
            let now = ProcessInfo.processInfo.systemUptime
            let visible = root.window?.occlusionState.contains(.visible) == true
            if let cached = sampledSlot, cached.slot == slot, cached.frame == frame, !visible || now - cached.at < Self.sampleInterval {
                colors = cached.colors
            } else {
                let resolved = LoomPluginComposerContrast.resolve(slot, samples: LoomPluginComposerContrast.samples(of: pluginView, in: frame))
                sampledSlot = (slot, frame, now, resolved)
                colors = resolved
            }
        }
        composer.updateSlot(slot, frame: frame, problem: problem, colors: colors)
        composer.embeddedView.frame = problem == .hidden ? .zero : frame
        composerHost.isHidden = !composer.showsEmbedded
    }

    private func composerLeft() {
        session.composerDidLeave()
        syncEmbeddedComposer()
        guard let window = root.window else { return }
        window.makeFirstResponder(pluginView.firstTextInputResponder() ?? pluginView)
    }

    func retheme(_ context: LoomUIContext) {
        let theme = context.theme
        pluginView.update(theme: session.uiContext(theme: theme))
        root.update(theme: context)
        composer?.retheme(theme)
        floatingChrome?.retheme(theme)
    }

    public func routeArrow(_ event: NSEvent) -> Bool {
        guard let window = root.window, let name = LoomView.keyName(event), ["up", "down", "left", "right"].contains(name),
              let focused = window.firstResponder as? NSView, focused.isDescendant(of: root) else { return false }
        if let composer, focused.isDescendant(of: composer.activeView) {
            return (name == "up" || name == "down") && composer.routeKey(name)
        }
        return pluginView.handleTaking("key", [.string(name), LoomView.keyModifiers(event.eventModifiers)])
    }

    public func takeTyping() -> Bool {
        guard let window = root.window else { return false }
        if let focused = window.firstResponder as? NSView, focused.isDescendant(of: root) { return true }
        if let composer, composer.focusForTyping() { return true }
        guard let responder = pluginView.firstTextInputResponder() else { return false }
        return window.makeFirstResponder(responder)
    }
}

public final class LoomPluginPage {
    static let badgeSize = NSSize(width: 180, height: 50)

    public let title: String
    public let surface: LoomPluginSurfaceView
    public var view: LoomView { surface.root }
    public let badge: LoomView?
    public let keepsInNavigation: Bool
    public var onDismiss: (() -> Void)?
    public var onBack: (() -> Void)?

    init(title: String, surface: LoomPluginSurfaceView, badge: LoomView? = nil, keepsInNavigation: Bool = false) {
        self.title = title; self.surface = surface; self.badge = badge; self.keepsInNavigation = keepsInNavigation
        surface.onBack = { [weak self] in self?.onBack?() }
    }

    public var ownsHeader: Bool { surface.floatingChrome != nil }
    public func close() { surface.session.cancel() }
    public func takeTyping() -> Bool { surface.takeTyping() }
    public func routeArrow(_ event: NSEvent) -> Bool { surface.routeArrow(event) }

    func retheme(_ context: LoomUIContext) {
        surface.retheme(context)
        badge?.update(theme: context)
    }

    func finish() {
        view.removeFromSuperview()
        let dismiss = onDismiss; onDismiss = nil; dismiss?()
    }
}

final class LoomPluginModal: NSObject, NSWindowDelegate {
    static let maximum = NSSize(width: 640, height: 720)
    static let preferred = NSSize(width: 440, height: 520)

    let window: LoomPluginModalWindow
    let surface: LoomPluginSurfaceView
    private weak var parent: NSWindow?

    static func size(within parent: NSRect) -> NSSize {
        NSSize(width: max(320, min(preferred.width, maximum.width, parent.width * 0.9)).rounded(),
               height: max(240, min(preferred.height, maximum.height, parent.height * 0.9)).rounded())
    }

    init(surface: LoomPluginSurfaceView, title: String, parent: NSWindow) {
        self.surface = surface; self.parent = parent
        let size = surface.root.frame.size
        let origin = NSPoint(x: (parent.frame.midX - size.width / 2).rounded(), y: (parent.frame.midY - size.height / 2).rounded())
        window = LoomPluginModalWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled, .closable],
                                       backing: .buffered, defer: false)
        super.init()
        window.title = title; window.isReleasedWhenClosed = false; window.hidesOnDeactivate = false
        window.contentMinSize = size; window.contentMaxSize = Self.maximum; window.delegate = self; window.contentView = surface.root
        window.onEscape = { [weak surface] in surface?.session.cancel() }
        window.setFrameOrigin(NSPoint(x: (parent.frame.midX - window.frame.width / 2).rounded(),
                                      y: (parent.frame.midY - window.frame.height / 2).rounded()))
    }

    func show() { parent?.addChildWindow(window, ordered: .above); window.makeKeyAndOrderFront(nil) }

    func finish() {
        window.onEscape = nil; window.delegate = nil
        window.parent?.removeChildWindow(window); window.orderOut(nil); window.contentView = nil; window.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { surface.session.cancel(); return false }
}

final class LoomPluginModalWindow: LoomPluginWindow {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, let onEscape { onEscape(); return }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
}
