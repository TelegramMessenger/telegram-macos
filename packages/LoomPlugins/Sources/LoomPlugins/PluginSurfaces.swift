import Foundation
import LoomCore
import LoomUI
import PlatformServices

extension LoomPlatformView {
    var platformHost: PlatformHost? { self as? PlatformHost }
    var platformWindow: PlatformWindow? { platformHost?.hostWindow ?? window as? PlatformWindow }
}

extension LoomPluginInterface {
    static func overlay(theme: LoomTheme) -> LoomApplicationPage {
        let overlay = page("plugin.overlay", theme: theme, state: [:], size: .zero)
        overlay.platformView.backgroundToken = "clear"
        overlay.platformView.acceptsFocus = false
        overlay.platformView.passesThroughUnpainted = true
        return overlay
    }
}

public final class LoomPluginSurfaceView {
    static let sampleInterval: TimeInterval = 3
    private let page: LoomApplicationPage
    var root: any LoomPageView { page.platformView }
    let content = LoomLayerSlot(flipped: false, interactive: true).view
    private lazy var composerPage = LoomPluginInterface.overlay(theme: pluginView.theme)
    var composerHost: any LoomPageView { composerPage.platformView }
    public let pluginView: any LoomPageView
    let session: LoomPluginSession
    var onBack: (() -> Void)?
    public private(set) var floatingChrome: LoomPluginFloatingChrome?
    public private(set) var composer: LoomPluginComposer?
    var chromeBottomInset: CGFloat = 0
    private var laying = false
    private var sampledSlot: (slot: LoomPluginComposerSlot, frame: CGRect, at: TimeInterval, colors: LoomPluginComposerColors)?

    func attachFloatingChrome(_ chrome: LoomPluginFloatingChrome) {
        floatingChrome = chrome
        chrome.host.adoptLayer(true)
        root.addSubview(chrome.host, positioned: .above, relativeTo: content)
        session.hostChrome = chrome
        root.needsLayout = true
    }

    func attachComposer(_ composer: LoomPluginComposer) {
        self.composer = composer
        composerHost.adoptLayer(true)
        composerHost.clipsContent(true)
        root.addSubview(composerHost, positioned: .above, relativeTo: content)
        root.addSubview(composer.view)
        composerHost.addSubview(composer.embeddedView)
        composer.onVisibilityChange = { [weak self] in
            guard let self, !self.laying else { return }
            self.root.set("strip", .bool(self.composer?.isShown == true))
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

    init(session: LoomPluginSession, pluginView: any LoomPageView, page: LoomApplicationPage) {
        self.session = session
        self.pluginView = pluginView
        self.page = page
        let root = self.root
        content.addSubview(pluginView)
        root.addSubview(content)
        page.onEvent = { [weak session] action, _ in
            if action == "close" { session?.cancel() }
        }
        root.claimsHitBeforeSubviews = { [weak root] point in
            root?.pageRect(id: "surfaceChrome")?.contains(point) == true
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
        root.set("strip", .bool(strip))
        root.updateNow()
        composer?.view.frame = root.pageRect(id: "surfaceComposer") ?? .zero
        content.frame = root.pageRect(id: "surfaceContent") ?? .zero
        pluginView.frame = content.bounds
        if composer != nil { composerHost.frame = content.frame }
        if let floatingChrome {
            floatingChrome.host.frame = content.frame
            var insets = floatingChrome.layout(width: content.bounds.width, leadingObstruction: trafficLightsEdge())
            insets.bottom = chromeBottomInset
            session.chromeInsetsChanged(insets)
        }
        return strip
    }

    func trafficLightsEdge() -> CGFloat {
        guard let window = root.platformWindow else { return 0 }
        let band = root.convert(CGRect(x: content.frame.minX, y: content.frame.minY,
                                  width: content.frame.width, height: LoomPluginFloatingChrome.band), to: nil)
        return window.titlebarButtonFrames.filter(band.intersects).reduce(0) { max($0, root.convert($1, from: nil).maxX - content.frame.minX) }
    }

    private lazy var composerAncestors: [Int32: Set<Int32>] = {
        let document = pluginView.runtime.document, nodes = document.nodes
        let composers = nodes.indices.filter { index in
            var source = nodes[index].kind == .image ? nodes[index].prop(.image) : nil
            if case let .expr(code)? = source, case let .push(start)? = document.exprs[Int(code)].code.first { source = .constant(start) }
            guard case let .constant(name)? = source else { return false }
            return name.asString?.hasPrefix(LoomPluginComposerSlot.prefix) == true
        }
        return Dictionary(uniqueKeysWithValues: composers.map { composer in
            var above = Set<Int32>(), pending = [Int32(composer)]
            while let node = pending.popLast() {
                pending += nodes.indices.lazy.filter { nodes[$0].children.contains(node) }.map(Int32.init).filter { above.insert($0).inserted }
            }
            return (Int32(composer), above)
        })
    }()

    private func composerPlace() -> (element: Element, ancestors: [Element])? {
        var latest: [Int32: Element] = [:]
        let found = pluginView.elements(where: { [composerAncestors] element in
            latest[element.node] = element
            return composerAncestors[element.node] != nil
        }, limit: 1).first
        return found.map { ($0, composerAncestors[$0.node]!.compactMap { latest[$0] }) }
    }

    private static func problem(_ element: Element, in ancestors: [Element], frame: CGRect, of view: any LoomPageView, slot: LoomPluginComposerSlot) -> LoomPluginComposerSlotProblem? {
        for current in [element] + ancestors {
            let style = current.style
            if style.hidden { return .hidden }
            if current !== element, style.opacity < 1 { return .transparent }
            if style.scale != 1 || style.scaleX != 1 || style.scaleY != 1 || style.rotation != 0 ||
                style.offsetX != 0 || style.offsetY != 0 || style.transform != .null { return .transformed }
            if current !== element {
                if current.kind.isScroll || current.kind == .list || current.kind == .hlist || current.isLazy { return .scrolled }
                if style.clip, !view.absoluteFrame(current).insetBy(dx: -0.5, dy: -0.5).contains(frame) { return .clipped }
            }
        }
        guard frame.width.isFinite, frame.height.isFinite, frame.width > 0, frame.height > 0 else { return .hidden }
        guard view.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame) else { return .clipped }
        let minimum = slot.minimumSize
        return frame.width < minimum.width || frame.height < minimum.height ? .tooSmall : nil
    }

    func syncEmbeddedComposer() {
        guard let composer else { return }
        defer { if !laying { session.composerLayoutChanged() } }
        guard !composerAncestors.isEmpty, let (element, ancestors) = composerPlace(), let slot = LoomPluginComposerSlot.parse(element.style.image) else {
            sampledSlot = nil
            composer.updateSlot(composerAncestors.isEmpty ? nil : composer.slot ?? LoomPluginComposerSlot(), frame: .zero, problem: composerAncestors.isEmpty ? nil : .hidden, colors: nil)
            composerHost.isHidden = true
            return
        }
        let frame = pluginView.absoluteFrame(element)
        let problem = Self.problem(element, in: ancestors, frame: frame, of: pluginView, slot: slot)
        var colors: LoomPluginComposerColors?
        if slot.style == .plain, problem == nil {
            let now = ProcessInfo.processInfo.systemUptime
            let visible = root.platformWindow?.isExposed == true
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
        page.update(context: context, themeOnly: true)
        composer?.retheme(theme)
        floatingChrome?.retheme(theme)
    }

    private static let arrows: [UInt16: String] = [123: "left", 124: "right", 125: "down", 126: "up"]

    public func routeArrow(_ event: PlatformInputEvent) -> Bool {
        guard let name = event.keyPress.flatMap({ Self.arrows[$0] }), Self.hasFocus(root) else { return false }
        if let composer, Self.hasFocus(composer.activeView) {
            return (name == "up" || name == "down") && composer.routeKey(name)
        }
        return pluginView.handleTaking("key", [.string(name), LoomModifierFlags(rawValue: event.modifiers.rawValue).names])
    }

    private static func hasFocus(_ view: any LoomPageView) -> Bool { view.platformHost.map { $0.hostWindow?.hasFocus(in: $0) == true } ?? false }

    public func takeTyping() -> Bool {
        guard let window = root.window else { return false }
        if Self.hasFocus(root) { return true }
        if let composer, composer.focusForTyping() { return true }
        guard let responder = pluginView.firstTextInputResponder() else { return false }
        return window.makeFirstResponder(responder)
    }
}

public final class LoomPluginPage {
    static let badgeSize = CGSize(width: 180, height: 50)

    public let title: String
    public let surface: LoomPluginSurfaceView
    public var view: any LoomPageView { surface.root }
    public var badge: (any LoomPageView)? { badgePage?.platformView }
    let badgePage: LoomApplicationPage?
    public let keepsInNavigation: Bool
    public var onDismiss: (() -> Void)?
    public var onBack: (() -> Void)?

    init(title: String, surface: LoomPluginSurfaceView, badge: LoomApplicationPage? = nil, keepsInNavigation: Bool = false) {
        self.title = title; self.surface = surface; badgePage = badge; self.keepsInNavigation = keepsInNavigation
        surface.onBack = { [weak self] in self?.onBack?() }
    }

    public var ownsHeader: Bool { surface.floatingChrome != nil }
    public func close() { surface.session.cancel() }
    public func takeTyping() -> Bool { surface.takeTyping() }
    public func routeArrow(_ event: PlatformInputEvent) -> Bool { surface.routeArrow(event) }

    func retheme(_ context: LoomUIContext) {
        surface.retheme(context)
        badgePage?.update(context: context, themeOnly: true)
    }

    func finish() {
        view.removeFromSuperview()
        let dismiss = onDismiss; onDismiss = nil; dismiss?()
    }
}

final class LoomPluginModal {
    static let maximum = CGSize(width: 640, height: 720)
    static let preferred = CGSize(width: 440, height: 520)

    let window: PlatformAuxiliaryWindow
    let surface: LoomPluginSurfaceView
    private weak var parent: PlatformWindow?

    static func size(within parent: CGRect) -> CGSize {
        CGSize(width: max(320, min(preferred.width, maximum.width, parent.width * 0.9)).rounded(),
               height: max(240, min(preferred.height, maximum.height, parent.height * 0.9)).rounded())
    }

    init(surface: LoomPluginSurfaceView, window: PlatformAuxiliaryWindow, parent: PlatformWindow) {
        self.surface = surface; self.window = window; self.parent = parent
        window.minimumContentSize = surface.root.frame.size; window.maximumContentSize = Self.maximum; window.content = surface.root.platformHost
        let cancel: () -> Void = { [weak surface] in surface?.session.cancel() }
        window.onEscape = cancel; window.onClose = cancel
        window.setFrame(Self.centered(window.frame.size, in: parent.frame))
    }

    static func centered(_ size: CGSize, in parent: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: (parent.midX - size.width / 2).rounded(), y: (parent.midY - size.height / 2).rounded()), size: size)
    }

    func show() { window.owner = parent; window.show(makingKey: true) }

    func finish() {
        window.onEscape = nil; window.onClose = nil
        window.owner = nil; window.hide(); window.content = nil; window.close()
    }
}
