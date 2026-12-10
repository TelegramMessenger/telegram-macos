import AppKit
import LoomCore
import LoomUI

final class LoomPluginComposerHostView: NSView {
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let hit = super.hitTest(point), hit !== self else { return nil }
        return hit
    }
}

public final class LoomPluginSurfaceView: NSView {
    public static let chromeHeight: CGFloat = 44
    static let sampleInterval: TimeInterval = 3
    let chrome: LoomView?
    let content = NSView()
    let composerHost = LoomPluginComposerHostView()
    public let pluginView: LoomView
    let session: LoomPluginSession
    var onClose: (() -> Void)?
    var onBack: (() -> Void)?
    public internal(set) var floatingChrome: LoomPluginFloatingChrome? {
        didSet {
            oldValue?.host.removeFromSuperview()
            if let floatingChrome {
                floatingChrome.host.wantsLayer = true
                addSubview(floatingChrome.host, positioned: .above, relativeTo: composerHost)
            }
            session.hostChrome = floatingChrome
            needsLayout = true
        }
    }
    private var laying = false
    private var sampledSlot: (slot: LoomPluginComposerSlot, frame: CGRect, at: TimeInterval, colors: LoomPluginComposerColors)?
    public internal(set) var composer: LoomPluginComposer? {
        didSet {
            oldValue?.view.removeFromSuperview()
            oldValue?.embeddedView.removeFromSuperview()
            if let composer {
                addSubview(composer.view)
                composerHost.addSubview(composer.embeddedView)
                composer.onVisibilityChange = { [weak self] in
                    guard let self, !self.laying else { return }
                    self.needsLayout = true
                    self.layoutSubtreeIfNeeded()
                }
                composer.resync = { [weak self] in self?.syncEmbeddedComposer() }
                composer.onLeave = { [weak self] in self?.composerLeft() }
                let previous = pluginView.onUpdate
                pluginView.onUpdate = { [weak self] metrics in
                    previous?(metrics)
                    self?.syncEmbeddedComposer()
                }
                syncEmbeddedComposer()
            }
            needsLayout = true
        }
    }

    init(session: LoomPluginSession, pluginView: LoomView, chrome: LoomView?) {
        self.session = session
        self.pluginView = pluginView
        self.chrome = chrome
        super.init(frame: NSRect(x: 0, y: 0, width: pluginView.frame.width, height: pluginView.frame.height + (chrome == nil ? 0 : Self.chromeHeight)))
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        content.addSubview(pluginView)
        addSubview(content)
        composerHost.wantsLayer = true
        composerHost.layer?.masksToBounds = true
        addSubview(composerHost, positioned: .above, relativeTo: content)
        if let chrome {
            addSubview(chrome)
            chrome.onEmit = { [weak self] action, _ in
                if action == "close" { self?.onClose?() }
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { false }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    public override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if let chrome, subview !== chrome, chrome.superview === self { addSubview(chrome, positioned: .above, relativeTo: nil) }
    }

    public override func layout() {
        laying = true
        defer { laying = false }
        super.layout()
        var strip = placeSubviews()
        guard let composer else { return }
        for _ in 0..<3 {
            syncEmbeddedComposer()
            guard composer.isShown != strip else { break }
            strip = placeSubviews()
        }
        session.composerLayoutChanged()
    }

    @discardableResult
    private func placeSubviews() -> Bool {
        let strip = composer?.isShown == true
        let height = chrome == nil ? 0 : min(Self.chromeHeight, bounds.height)
        let composerHeight = strip ? min(LoomPluginComposer.height, max(0, bounds.height - height)) : 0
        chrome?.frame = NSRect(x: 0, y: bounds.maxY - height, width: bounds.width, height: height)
        composer?.view.frame = NSRect(x: 0, y: 0, width: bounds.width, height: composerHeight)
        content.frame = NSRect(x: 0, y: composerHeight, width: bounds.width, height: max(0, bounds.height - height - composerHeight))
        pluginView.frame = content.bounds
        composerHost.frame = content.frame
        if let floatingChrome {
            floatingChrome.host.frame = content.frame
            let insets = floatingChrome.layout(width: content.bounds.width, leadingObstruction: trafficLightsEdge())
            session.chromeInsetsChanged(insets)
        }
        return strip
    }

    func trafficLightsEdge() -> CGFloat {
        guard let window else { return 0 }
        let band = convert(NSRect(x: content.frame.minX, y: content.frame.maxY - LoomPluginFloatingChrome.band,
                                  width: content.frame.width, height: LoomPluginFloatingChrome.band), to: nil)
        var edge: CGFloat = 0
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(kind), !button.isHidden, let superview = button.superview else { continue }
            let frame = superview.convert(button.frame, to: nil)
            guard frame.intersects(band) else { continue }
            edge = max(edge, convert(frame, from: nil).maxX - content.frame.minX)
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
        guard let element = Self.composerSlot(in: pluginView), let slot = LoomPluginComposerSlot.parse(element.style.image) else {
            sampledSlot = nil
            composer.updateSlot(nil, frame: .zero, problem: nil, colors: nil)
            composerHost.isHidden = true
            session.composerLayoutChanged()
            return
        }
        let frame = pluginView.absoluteFrame(element)
        let problem = Self.problem(element, frame: frame, in: pluginView, slot: slot)
        var colors: LoomPluginComposerColors?
        if slot.style == .plain, problem == nil {
            let now = ProcessInfo.processInfo.systemUptime
            let visible = window?.occlusionState.contains(.visible) == true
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
        session.composerLayoutChanged()
    }

    private func composerLeft() {
        session.composerDidLeave()
        syncEmbeddedComposer()
        guard let window else { return }
        window.makeFirstResponder(pluginView.firstTextInputResponder() ?? pluginView)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if composer != nil { session.composerLayoutChanged() }
    }

    func retheme(_ theme: LoomTheme) {
        pluginView.update(theme: session.uiContext(theme: theme))
        chrome?.update(theme: LoomUIContext(theme: theme, localize: { $0 }))
        composer?.retheme(theme)
        floatingChrome?.retheme(theme)
    }

    public var badgeText: String? { chrome?.element(id: "badge-text")?.style.text }

    public func routeArrow(_ event: NSEvent) -> Bool {
        guard let window, let name = LoomView.keyName(event), ["up", "down", "left", "right"].contains(name),
              let focused = window.firstResponder as? NSView, focused.isDescendant(of: self) else { return false }
        if let composer, focused.isDescendant(of: composer.activeView) {
            return (name == "up" || name == "down") && composer.routeKey(name)
        }
        return pluginView.handleTaking("key", [.string(name), LoomView.keyModifiers(event.modifierFlags)])
    }

    public func takeTyping() -> Bool {
        guard let window else { return false }
        if let focused = window.firstResponder as? NSView, focused.isDescendant(of: self) { return true }
        if let composer, composer.focusForTyping() { return true }
        guard let responder = pluginView.firstTextInputResponder() else { return false }
        return window.makeFirstResponder(responder)
    }
}

public final class LoomPluginPage {
    static let badgeSize = NSSize(width: 180, height: 50)

    public let title: String
    public let view: LoomPluginSurfaceView
    public let badge: LoomView?
    public let keepsInNavigation: Bool
    public var onDismiss: (() -> Void)?
    public var onBack: (() -> Void)?
    private(set) var closed = false

    init(title: String, view: LoomPluginSurfaceView, badge: LoomView? = nil, keepsInNavigation: Bool = false) {
        self.title = title
        self.view = view
        self.badge = badge
        self.keepsInNavigation = keepsInNavigation
        view.onBack = { [weak self] in self?.onBack?() }
    }

    public var ownsHeader: Bool { view.floatingChrome != nil }

    public func close() { view.onClose?() }

    public func takeTyping() -> Bool { view.takeTyping() }

    public func routeArrow(_ event: NSEvent) -> Bool { view.routeArrow(event) }

    func retheme(_ theme: LoomTheme, localize: @escaping (String) -> String) {
        view.retheme(theme)
        badge?.update(theme: LoomUIContext(theme: theme, localize: localize))
    }

    func finish() {
        guard !closed else { return }
        closed = true
        view.onClose = nil
        view.removeFromSuperview()
        let dismiss = onDismiss
        onDismiss = nil
        dismiss?()
    }
}

final class LoomPluginModal: NSObject, NSWindowDelegate {
    static let maximum = NSSize(width: 640, height: 720)
    static let preferred = NSSize(width: 440, height: 520)

    let window: LoomPluginModalWindow
    let surface: LoomPluginSurfaceView
    private weak var parent: NSWindow?
    var onClose: (() -> Void)?

    static func size(within parent: NSRect) -> NSSize {
        NSSize(width: max(320, min(preferred.width, maximum.width, parent.width * 0.9)).rounded(),
               height: max(240, min(preferred.height, maximum.height, parent.height * 0.9)).rounded())
    }

    init(surface: LoomPluginSurfaceView, title: String, parent: NSWindow) {
        self.surface = surface
        self.parent = parent
        let size = surface.frame.size
        let origin = NSPoint(x: (parent.frame.midX - size.width / 2).rounded(), y: (parent.frame.midY - size.height / 2).rounded())
        window = LoomPluginModalWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled, .closable],
                                       backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.contentMinSize = size
        window.contentMaxSize = Self.maximum
        window.delegate = self
        window.contentView = surface
        window.onEscape = { [weak self] in self?.onClose?() }
        surface.onClose = { [weak self] in self?.onClose?() }
        let centered = NSPoint(x: (parent.frame.midX - window.frame.width / 2).rounded(),
                               y: (parent.frame.midY - window.frame.height / 2).rounded())
        window.setFrameOrigin(centered)
    }

    func show() {
        parent?.addChildWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        if let onClose { onClose() } else { finish() }
    }

    func finish() {
        onClose = nil
        surface.onClose = nil
        window.onEscape = nil
        window.delegate = nil
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { onClose?(); return false }
}

final class LoomPluginModalWindow: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, let onEscape {
            onEscape()
            return
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard screen != nil || !NSScreen.screens.isEmpty else { return frameRect }
        return super.constrainFrameRect(frameRect, to: screen)
    }
}
