import AppKit
import LoomCompilerXPC
import LoomCore
import LoomUI

public enum LoomPluginOverlayTarget: Hashable, CustomStringConvertible {
    case window
    case chat
    case chatList
    case leftColumn
    case rightColumn
    case profile
    case screen(String)

    public init?(_ raw: String) {
        switch raw {
        case "window": self = .window
        case "chat": self = .chat
        case "chatList": self = .chatList
        case "leftColumn": self = .leftColumn
        case "rightColumn": self = .rightColumn
        case "profile": self = .profile
        default:
            guard raw.hasPrefix("screen:") else { return nil }
            let id = String(raw.dropFirst(7))
            guard Self.isScreenID(id) else { return nil }
            self = .screen(id)
        }
    }

    public var description: String {
        switch self {
        case .window: return "window"
        case .chat: return "chat"
        case .chatList: return "chatList"
        case .leftColumn: return "leftColumn"
        case .rightColumn: return "rightColumn"
        case .profile: return "profile"
        case let .screen(id): return "screen:" + id
        }
    }

    public static let documented: [(target: String, covers: String)] = [
        ("window", "the whole main window: both columns and the title area"),
        ("leftColumn", "the left column: the chat list with the folders sidebar, or whatever shows there instead (archive, contacts, calls, the settings list); it stays while that content changes"),
        ("rightColumn", "the right column: whatever is open there (a chat, a profile, a settings page or the empty placeholder); it stays while the user navigates and follows the column through resizes"),
        ("chatList", "the chat list itself"),
        ("chat", "the open chat; context.peerId is that chat"),
        ("profile", "the open profile; context.peerId is that peer"),
        ("screen:<screen id>", "one Telegram screen or modal by id, for example screen:audio.profileplayer (the music player)")
    ]

    public static var documentedText: String {
        documented.map { "\"\($0.target)\" covers \($0.covers)" }.joined(separator: "; ")
    }

    static func isScreenID(_ id: String) -> Bool {
        let bytes = id.utf8
        guard (1...100).contains(bytes.count), let first = bytes.first, (97...122).contains(first), bytes.last != 46 else { return false }
        return bytes.allSatisfy { (97...122).contains($0) || (65...90).contains($0) || (48...57).contains($0) || $0 == 46 || $0 == 45 || $0 == 95 }
    }
}

public enum LoomPluginOverlayProfile {
    static let particleSymbols = LoomSandboxEffects.particleSymbols

    static let particleStrings: Set<String> = ["color", "image", "shape", "mode", "renderMode"]

    static let particleNumbers: Set<String> = [
        "birthRate", "lifetime", "lifetimeRange", "velocity", "velocityRange", "direction", "emissionRange", "spin", "spinRange",
        "scale", "scaleRange", "scaleSpeed", "alphaSpeed", "alphaRange", "xAcceleration", "yAcceleration", "colorRange",
        "size", "x", "y", "width", "height"
    ]

    static let maximums: [String: Double] = [
        "birthRate": LoomPluginLimits.overlayParticleBirthRate,
        "lifetime": LoomPluginLimits.overlayParticleLifetime,
        "lifetimeRange": LoomPluginLimits.overlayParticleLifetimeRange,
        "size": LoomPluginLimits.overlayParticleSize,
        "scale": LoomPluginLimits.overlayParticleScale,
        "scaleRange": LoomPluginLimits.overlayParticleScale
    ]

    static let clearedProps: Set<PropKey> = [.background, .gradient, .backdrop, .shadow, .borderColor, .borderWidth]

    static func clearingRoot(_ document: Document) -> Document {
        var cleared = document
        var pending = [cleared.root]
        var visited = Set<Int32>()
        while let index = pending.popLast(), cleared.nodes.indices.contains(Int(index)), visited.insert(index).inserted {
            let kind = cleared.nodes[Int(index)].kind
            cleared.nodes[Int(index)].props.removeAll { clearedProps.contains($0.key) }
            if kind == .conditional || kind == .bind { pending.append(contentsOf: cleared.nodes[Int(index)].children) }
        }
        return cleared
    }

    static func clearTheme(_ theme: LoomTheme) -> LoomTheme {
        var cleared = theme
        let clear = CGColor(red: 0, green: 0, blue: 0, alpha: 0)
        var colors = theme.colors
        for key in colors.keys where key.lowercased().contains("background") || ["surface", "card"].contains(key) {
            colors[key] = clear
        }
        colors["clear"] = clear
        cleared.colors = colors
        cleared.wallpaper = nil
        cleared.wallpaperProvider = nil
        return cleared
    }

    public static var interactionGuide: String {
        "Interactive parts: an element with .onTap, .onDrag, .onHover, .onLongPress, .onDoubleTap, .onPress or a Button takes the mouse inside its own frame; everything else passes through to Telegram. It takes clicks only while it is visibly painted (a background, image or text at opacity \(LoomPluginLimits.overlayInteractiveOpacity) or more, parents included), at most \(Int(LoomPluginLimits.overlayInteractiveSide)) × \(Int(LoomPluginLimits.overlayInteractiveSide)) pt, while all interactive parts together cover at most \(Int(LoomPluginLimits.overlayInteractiveCoverage * 100))% of the target, and while it isn't moving (keep the clickable view still and animate a child inside it). An overlay never takes keyboard focus. A click can open a message with await plugin.openChat(peerId, messageId) (needs messages.read; an overlay may call it only while handling a click or key). Keep a dragged position with .onDrag, plugin.remember(key, value) and state pos = … from plugin.recall(key, fallback) (up to \(LoomPluginLimits.rememberedKeys) keys of \(LoomPluginLimits.rememberedValueBytes) bytes, kept across launches, no prompt); .geometry($size) on the root gives the overlay size to keep it inside."
    }

    public static var guide: String {
        "Overlay particles: at most \(LoomPluginLimits.overlayEmitters) emitters, outside for loops and lists, with literal options; birthRate <= \(Int(LoomPluginLimits.overlayParticleBirthRate)), lifetime <= \(Int(LoomPluginLimits.overlayParticleLifetime)) s, lifetimeRange <= \(Int(LoomPluginLimits.overlayParticleLifetimeRange)) s, size <= \(Int(LoomPluginLimits.overlayParticleSize)), up to \(LoomPluginLimits.overlayEmitterCells) cells, and at most \(LoomPluginLimits.overlayParticles) particles alive at once (birthRate × (lifetime + lifetimeRange) summed over cells). image: is one of the SF Symbols \(particleSymbols.sorted().joined(separator: ", ")); no image draws a soft dot. At most \(LoomPluginLimits.overlayShaders) views with .shader (the built-in shaders) and \(LoomPluginLimits.overlayScenes) Scene3D."
    }

    static func validate(_ document: Document) throws {
        var emitters: [Int] = []
        var live = 0.0
        var shaders = 0
        var scenes = 0
        for (index, node) in document.nodes.enumerated() {
            if node.kind == .scene3D { scenes += 1 }
            if node.prop(.shader) != nil { shaders += 1 }
            let spec = node.prop(.particles)
            guard node.kind == .particles || spec != nil else { continue }
            emitters.append(index)
            var fields = LoomRecord()
            if let spec {
                guard case let .constant(.record(record)) = spec else {
                    throw LoomPluginError.denied("Overlay particles take literal options such as Particles(birthRate: 12, lifetime: 10, color: \"#ffffff\"); switch emitters on and off with if")
                }
                fields = record
            }
            if node.kind == .particles, let image = node.prop(.image) {
                guard case let .constant(.string(name)) = image, name.isEmpty || particleSymbols.contains(name) else {
                    throw LoomPluginError.denied("Overlay particles draw a soft dot or one of the SF Symbols \(particleSymbols.sorted().joined(separator: ", "))")
                }
            }
            live += try load(fields, inherited: nil)
        }
        guard emitters.count <= LoomPluginLimits.overlayEmitters else {
            throw LoomPluginError.budget("Overlays use at most \(LoomPluginLimits.overlayEmitters) particle emitters")
        }
        guard live <= Double(LoomPluginLimits.overlayParticles) else {
            throw LoomPluginError.budget("Overlay particles would keep about \(Int(live.rounded())) alive at once; the limit is \(LoomPluginLimits.overlayParticles). Lower birthRate or lifetime")
        }
        guard shaders <= LoomPluginLimits.overlayShaders else {
            throw LoomPluginError.budget("Overlays use at most \(LoomPluginLimits.overlayShaders) views with .shader")
        }
        guard scenes <= LoomPluginLimits.overlayScenes else {
            throw LoomPluginError.budget("Overlays use at most \(LoomPluginLimits.overlayScenes) Scene3D")
        }
        guard !emitters.isEmpty else { return }
        var repeated = Set<Int>()
        var pending = document.nodes.filter { $0.kind == .forEach || $0.kind == .list || $0.kind == .hlist }.flatMap(\.children)
        while let index = pending.popLast() {
            guard document.nodes.indices.contains(Int(index)), repeated.insert(Int(index)).inserted else { continue }
            pending.append(contentsOf: document.nodes[Int(index)].children)
        }
        guard repeated.isDisjoint(with: emitters) else {
            throw LoomPluginError.budget("Overlay particle emitters can't repeat inside for loops or lists; use cells for several kinds of particles")
        }
    }

    private static func load(_ fields: LoomRecord, inherited: LoomRecord?) throws -> Double {
        for (key, value) in fields {
            if key == "cells" {
                guard inherited == nil, case let .list(cells) = value, (1...LoomPluginLimits.overlayEmitterCells).contains(cells.count) else {
                    throw LoomPluginError.denied("Overlay particles take 1–\(LoomPluginLimits.overlayEmitterCells) cells, each a record of particle options without cells")
                }
            } else if key == "image" {
                guard let name = value.asString, particleSymbols.contains(name) else {
                    throw LoomPluginError.denied("Overlay particle image must be one of the SF Symbols \(particleSymbols.sorted().joined(separator: ", "))")
                }
            } else if particleStrings.contains(key) {
                switch value {
                case .string, .record: break
                default: throw LoomPluginError.denied("Overlay particle option \(key) takes a string")
                }
            } else if particleNumbers.contains(key) {
                guard let number = value.asDouble, number.isFinite, abs(number) <= (maximums[key] ?? 1000) else {
                    throw LoomPluginError.budget("Overlay particle option \(key) must be a number of at most \(Int(maximums[key] ?? 1000))")
                }
            } else {
                throw LoomPluginError.denied("Overlay particles don't support \(key)")
            }
        }
        if case let .list(cells)? = fields["cells"] {
            return try cells.reduce(0) { total, cell in
                guard case let .record(record) = cell else {
                    throw LoomPluginError.denied("Each overlay particle cell is a record of particle options")
                }
                return total + (try load(record, inherited: fields))
            }
        }
        func number(_ key: String, _ fallback: Double) -> Double {
            fields[key]?.asDouble ?? inherited?[key]?.asDouble ?? fallback
        }
        return max(0, number("birthRate", 10)) * max(0.01, number("lifetime", 2) + max(0, number("lifetimeRange", 0)))
    }
}

public final class LoomPluginOverlayView: NSView {
    struct Item {
        let key: String
        let session: LoomPluginSession
        let view: LoomView
    }

    private(set) var items: [Item] = []
    public private(set) var paused = false
    public private(set) var exclusions: [NSRect] = []
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var windowVisible: (NSWindow) -> Bool = { $0.isVisible && $0.occlusionState.contains(.visible) }
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        unobserve()
        if let superviewFrame { NotificationCenter.default.removeObserver(superviewFrame) }
    }

    public var pluginViews: [LoomView] { items.map(\.view) }

    func exclude(_ rects: [NSRect]) {
        let visible = rects.map { $0.intersection(bounds) }.filter { !$0.isEmpty }
        guard visible != exclusions else { return }
        exclusions = visible
        guard let layer else { return }
        guard !visible.isEmpty else {
            layer.mask = nil
            return
        }
        let path = CGMutablePath()
        path.addRect(bounds)
        for rect in visible { path.addRect(rect) }
        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.path = path
        mask.fillRule = .evenOdd
        layer.mask = mask
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, !paused, let superview else { return nil }
        let local = convert(point, from: superview)
        if exclusions.contains(where: { $0.contains(local) }) { return nil }
        for item in items.reversed() {
            let inner = item.view.convert(local, from: self)
            guard let element = item.view.deepestElement(at: inner, where: Self.takesPointer),
                  Self.admits(element, in: item.view, area: bounds.width * bounds.height) else { continue }
            return item.view.hitTest(local)
        }
        return nil
    }

    static func takesPointer(_ element: Element) -> Bool {
        let style = element.style
        guard !style.disabled else { return false }
        return element.kind == .button || style.onTap != nil || style.onLongPress != nil || style.onDoubleTap != nil ||
            style.onDrag != nil || style.onHover != nil || style.onPress != nil
    }

    static func admits(_ element: Element, in view: LoomView, area: CGFloat) -> Bool {
        let frame = view.renderedFrame(element)
        let side = LoomPluginLimits.overlayInteractiveSide
        guard frame.width <= side, frame.height <= side, frame.width * frame.height > 0 else { return false }
        let covered = view.elements(where: takesPointer, limit: 64).reduce(CGFloat(0)) { total, other in
            let rect = view.renderedFrame(other)
            return total + max(0, rect.width) * max(0, rect.height)
        }
        guard covered <= area * LoomPluginLimits.overlayInteractiveCoverage else { return false }
        guard let layer = element.renderObject as? CALayer else { return false }
        var opacity: Float = 1
        var current: CALayer? = layer
        while let item = current, item !== view.layer {
            let shown = item.presentation() ?? item
            if shown.isHidden { return false }
            opacity *= shown.opacity
            if moving(item) { return false }
            current = item.superlayer
        }
        guard opacity >= LoomPluginLimits.overlayInteractiveOpacity else { return false }
        var budget = 64
        return painted(layer, budget: &budget)
    }

    private static let movingKeys = ["position", "transform", "bounds", "anchorPoint"]

    private static func moving(_ layer: CALayer) -> Bool {
        guard let keys = layer.animationKeys(), !keys.isEmpty else { return false }
        return keys.contains { key in
            guard let animation = layer.animation(forKey: key) as? CAPropertyAnimation, let path = animation.keyPath else {
                return movingKeys.contains { key.hasPrefix($0) }
            }
            return movingKeys.contains { path.hasPrefix($0) }
        }
    }

    private static func painted(_ layer: CALayer, budget: inout Int) -> Bool {
        guard budget > 0 else { return false }
        budget -= 1
        let shown = layer.presentation() ?? layer
        guard !shown.isHidden, shown.opacity >= 0.05 else { return false }
        if let color = shown.backgroundColor, color.alpha >= CGFloat(LoomPluginLimits.overlayInteractiveOpacity) { return true }
        if layer.contents != nil { return true }
        if let shape = layer as? CAShapeLayer, let fill = shape.fillColor, fill.alpha >= CGFloat(LoomPluginLimits.overlayInteractiveOpacity) { return true }
        for child in layer.sublayers ?? [] where painted(child, budget: &budget) { return true }
        return false
    }

    public override func isAccessibilityElement() -> Bool { false }

    public override func accessibilityChildren() -> [Any]? { [] }

    public override var acceptsFirstResponder: Bool { false }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observe()
        updateActivity()
    }

    private var superviewFrame: NSObjectProtocol?

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let superviewFrame { NotificationCenter.default.removeObserver(superviewFrame) }
        superviewFrame = nil
        guard let superview else { return }
        frame = superview.bounds
        superviewFrame = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: superview, queue: nil) { [weak self] _ in
            guard let self, let superview = self.superview, self.frame != superview.bounds else { return }
            self.frame = superview.bounds
        }
    }

    func add(_ item: Item) {
        item.view.frame = bounds
        item.view.autoresizingMask = [.width, .height]
        item.view.acceptsFocus = false
        item.view.setAccessibilityElement(false)
        items.append(item)
        addSubview(item.view)
    }

    func remove(_ session: LoomPluginSession) {
        items.removeAll { item in
            guard item.session === session else { return false }
            item.view.removeFromSuperview()
            return true
        }
    }

    func cancelAll() {
        let current = items
        items.removeAll()
        for item in current {
            item.session.onCancel = nil
            item.session.cancel()
            item.view.removeFromSuperview()
        }
    }

    func updateActivity() {
        let reduced = reducesMotion()
        let visible = window.map(windowVisible) ?? false
        isHidden = reduced
        setPaused(reduced || !visible)
    }

    private func setPaused(_ value: Bool) {
        guard paused != value else { return }
        paused = value
        guard let layer else { return }
        if value {
            let now = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            layer.timeOffset = now
        } else {
            let pausedAt = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - pausedAt
        }
    }

    private func observe() {
        unobserve()
        guard let window else { return }
        let center = NotificationCenter.default
        let update: (Notification) -> Void = { [weak self] _ in self?.updateActivity() }
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            observers.append((center, center.addObserver(forName: name, object: window, queue: .main, using: update)))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append((workspace, workspace.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main, using: update)))
    }

    private func unobserve() {
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
    }
}

public struct LoomPluginOverlayPlacement {
    public let target: LoomPluginOverlayTarget
    public weak var container: NSView?
    public let peer: LoomPluginPeer?
    public let payload: Value?

    public init(target: LoomPluginOverlayTarget, container: NSView, peer: LoomPluginPeer? = nil, payload: Value? = nil) {
        self.target = target
        self.container = container
        self.peer = peer
        self.payload = payload
    }
}

public final class LoomPluginOverlays {
    private final class Attachment {
        weak var container: NSView?
        let target: LoomPluginOverlayTarget
        var peer: LoomPluginPeer?
        var payload: Value?
        let view: LoomPluginOverlayView

        init(container: NSView, target: LoomPluginOverlayTarget, peer: LoomPluginPeer?, payload: Value?) {
            self.container = container
            self.target = target
            self.peer = peer
            self.payload = payload
            view = LoomPluginOverlayView(frame: container.bounds)
        }

        var context: LoomPluginContext { .overlay(target, peer: peer, payload: payload) }
    }

    private let runtime: LoomPluginRuntime
    private let theme: () -> LoomTheme
    private let locale: () -> Locale
    private var attachments: [Attachment] = []
    private var contextPlacement: LoomPluginOverlayPlacement?
    var configure: ((LoomPluginOverlayView) -> Void)?
    public var visibleTargets: (() -> [LoomPluginOverlayPlacement])?

    public init(runtime: LoomPluginRuntime, theme: @escaping () -> LoomTheme, locale: @escaping () -> Locale = { .current }) {
        self.runtime = runtime
        self.theme = theme
        self.locale = locale
        runtime.composerLayoutChanged = { [weak self] in self?.excludeComposers() }
    }

    func excludeComposers() {
        for attachment in attachments {
            let view = attachment.view
            guard let window = view.window else {
                view.exclude([])
                continue
            }
            view.exclude(runtime.composerFrames(in: window).map { view.convert($0, from: nil) })
        }
    }

    deinit { detachAll() }

    public func wants(_ target: LoomPluginOverlayTarget) -> Bool {
        !runtime.overlays(target).isEmpty
    }

    @discardableResult
    public func attach(_ target: LoomPluginOverlayTarget, peer: LoomPluginPeer? = nil, payload: Value? = nil, to container: NSView) -> LoomPluginOverlayView? {
        prune()
        let payload = payload.flatMap(Self.sanitized)
        if let existing = attachments.first(where: { $0.container === container }) {
            guard existing.target == target else {
                detach(from: container)
                return attach(target, peer: peer, payload: payload, to: container)
            }
            let changed = existing.peer != peer || existing.payload != payload
            existing.peer = peer
            existing.payload = payload
            if changed { reinvoke(existing) }
            sync(existing)
            return existing.view.superview == nil ? nil : existing.view
        }
        let attachment = Attachment(container: container, target: target, peer: peer, payload: payload)
        configure?(attachment.view)
        attachments.append(attachment)
        sync(attachment)
        return attachment.view.superview == nil ? nil : attachment.view
    }

    public func showContext(_ target: LoomPluginOverlayTarget?, peer: LoomPluginPeer?, in container: NSView?) {
        if let previous = contextPlacement?.container, previous !== container {
            detach(from: previous)
        }
        guard let target, let container else {
            contextPlacement = nil
            return
        }
        contextPlacement = LoomPluginOverlayPlacement(target: target, container: container, peer: peer)
        if wants(target) {
            attach(target, peer: peer, to: container)
        } else {
            detach(from: container)
        }
    }

    public func update(payload: Value?, for container: NSView) {
        guard let attachment = attachments.first(where: { $0.container === container }) else { return }
        let payload = payload.flatMap(Self.sanitized)
        guard attachment.payload != payload else { return }
        attachment.payload = payload
        reinvoke(attachment)
    }

    public func detach(from container: NSView) {
        let removed = attachments.filter { $0.container === container || $0.container == nil }
        attachments.removeAll { $0.container === container || $0.container == nil }
        for attachment in removed { close(attachment) }
    }

    public func detach(_ target: LoomPluginOverlayTarget) {
        let removed = attachments.filter { $0.target == target }
        attachments.removeAll { $0.target == target }
        for attachment in removed { close(attachment) }
    }

    public func detachAll() {
        let removed = attachments
        attachments.removeAll()
        for attachment in removed { close(attachment) }
    }

    public func refresh() {
        prune()
        let hidden = attachments.filter { $0.container?.window == nil }
        attachments.removeAll { $0.container?.window == nil }
        for attachment in hidden { close(attachment) }
        for placement in visibleTargets?() ?? [] {
            guard let container = placement.container else { continue }
            attach(placement.target, peer: placement.peer, payload: placement.payload, to: container)
        }
        if let placement = contextPlacement, let container = placement.container, container.window != nil {
            attach(placement.target, peer: placement.peer, to: container)
        }
        for attachment in attachments { sync(attachment) }
    }

    public func updateTheme() {
        let current = theme()
        for attachment in attachments {
            for item in attachment.view.items {
                item.view.update(theme: item.session.uiContext(theme: current))
            }
        }
    }

    public func overlay(in container: NSView) -> LoomPluginOverlayView? {
        attachments.first { $0.container === container }?.view
    }

    public var attachedTargets: [LoomPluginOverlayTarget] {
        attachments.filter { $0.container != nil && $0.view.superview != nil }.map(\.target)
    }

    static func sanitized(_ value: Value) -> Value? {
        guard case let .record(record) = value else { return nil }
        var fields: [String: Value] = [:]
        for (key, item) in record where fields.count < LoomPluginLimits.overlayPayloadFields && LoomPluginManifest.identifier(key.lowercased()) {
            switch item {
            case let .string(text):
                var bytes = text.utf8.prefix(LoomPluginLimits.overlayPayloadTextBytes)
                while !bytes.isEmpty && String(bytes: bytes, encoding: .utf8) == nil { bytes = bytes.dropLast() }
                fields[key] = .string(String(decoding: bytes, as: UTF8.self))
            case .bool, .int:
                fields[key] = item
            case let .double(number) where number.isFinite:
                fields[key] = item
            default:
                continue
            }
        }
        return fields.isEmpty ? nil : .record(LoomRecord(fields))
    }

    private func prune() {
        let stale = attachments.filter { $0.container == nil }
        attachments.removeAll { $0.container == nil }
        for attachment in stale { close(attachment) }
    }

    private func close(_ attachment: Attachment) {
        attachment.view.cancelAll()
        attachment.view.removeFromSuperview()
    }

    private func reinvoke(_ attachment: Attachment) {
        let context = attachment.context
        for item in attachment.view.items { item.session.reinvoke(context) }
    }

    private func sync(_ attachment: Attachment) {
        guard let container = attachment.container else { return }
        let items = runtime.overlays(attachment.target)
        let wanted = Set(items.map { $0.pluginID + ":" + $0.entryID })
        for item in attachment.view.items where !wanted.contains(item.key) || !item.session.active ||
            runtime.registry.record(item.session.id)?.digest != item.session.digest {
            item.session.onCancel = nil
            item.session.cancel()
            attachment.view.remove(item.session)
        }
        let open = Set(attachment.view.items.map(\.key))
        for item in items {
            let key = item.pluginID + ":" + item.entryID
            guard !open.contains(key), let session = try? runtime.open(item, context: attachment.context) else { continue }
            guard let view = session.makeView(theme: theme(), locale: locale(), frame: container.bounds) else {
                session.cancel()
                continue
            }
            session.onCancel = { [weak overlay = attachment.view, weak session] in
                guard let overlay, let session else { return }
                overlay.remove(session)
                if overlay.items.isEmpty { overlay.removeFromSuperview() }
            }
            attachment.view.add(.init(key: key, session: session, view: view))
        }
        if attachment.view.items.isEmpty {
            attachment.view.removeFromSuperview()
            return
        }
        attachment.view.frame = container.bounds
        if attachment.view.superview !== container || container.subviews.last !== attachment.view {
            container.addSubview(attachment.view, positioned: .above, relativeTo: nil)
        }
        attachment.view.updateActivity()
        excludeComposers()
    }
}
