import Foundation
import LoomCompilerXPC
import LoomCore
import LoomUI
import PlatformServices

extension LoomPluginOverlayProfile {
    static func clearTheme(_ theme: LoomTheme) -> LoomTheme {
        var cleared = theme
        let clear = LoomColor(red: 0, green: 0, blue: 0, alpha: 0)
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
}

public final class LoomPluginOverlayView {
    struct Item {
        let key: String
        let session: LoomPluginSession
        let view: any LoomPageView
    }

    private let page: LoomApplicationPage
    public var host: any LoomPageView { page.platformView }
    private(set) var items: [Item] = []
    public private(set) var paused = false
    public private(set) var exclusions: [CGRect] = []
    private weak var container: PlatformHost?
    var reducesMotion: () -> Bool = { Platform.current.accessibility.reduceMotion }
    var windowVisible: (PlatformWindow) -> Bool = { $0.isExposed }
    var compositor: PlatformCompositor = Platform.current.compositor
    private var masked = true
    private var displayObservation: PlatformObservation?
    private var containerFrame: NSObjectProtocol?
    private lazy var windowWatch = PlatformWindowWatch([.occlusion, .minimization]) { [weak self] _ in self?.updateActivity() }

    init(theme: LoomTheme) {
        page = LoomPluginInterface.page("plugin.overlay", theme: theme, state: [:], size: .zero)
        host.backgroundToken = "clear"
        host.acceptsFocus = false
        host.passesThroughUnpainted = true
        host.adoptLayer(true)
        host.hostHitTest = { [weak self] point, _ in
            guard let self, let (view, local) = self.target(at: point) else { return nil }
            return view.hitTest(local)
        }
        host.onWindowChange = { [weak self] change in
            if case .attachment = change { self?.observe() }
        }
    }

    deinit { if let containerFrame { NotificationCenter.default.removeObserver(containerFrame) } }

    var isMounted: Bool { host.superview != nil }

    func mount(in container: PlatformHost) {
        guard let slot = host.platformHost else { return }
        host.frame = container.bounds
        guard self.container !== container || host.superview?.subviews.last !== host else { return }
        self.container = container
        container.attachSlot(slot, below: nil)
        if let containerFrame { NotificationCenter.default.removeObserver(containerFrame) }
        containerFrame = NotificationCenter.default.addObserver(forName: LoomPlatformView.frameDidChangeNotification, object: container, queue: nil) { [weak self] _ in
            guard let self, let container = self.container, self.host.frame != container.bounds else { return }
            self.host.frame = container.bounds
        }
    }

    func unmount() {
        container = nil
        host.removeFromSuperview()
        if let containerFrame { NotificationCenter.default.removeObserver(containerFrame) }
        containerFrame = nil
    }

    func exclude(_ rects: [CGRect]) {
        let visible = rects.map { $0.intersection(host.bounds) }.filter { !$0.isEmpty }
        guard visible != exclusions else { return }
        exclusions = visible
        masked = host.platformHost.map { compositor.exclude(visible, from: $0) } ?? visible.isEmpty
        updateActivity()
    }

    private func target(at point: CGPoint) -> (any LoomPageView, CGPoint)? {
        guard !host.isHidden, !paused, let superview = host.superview else { return nil }
        let local = host.convert(point, from: superview)
        if exclusions.contains(where: { $0.contains(local) }) { return nil }
        for item in items.reversed() {
            let inner = item.view.convert(local, from: host)
            guard let element = item.view.deepestElement(at: inner, where: Self.takesPointer),
                  Self.admits(element, in: item.view, area: host.bounds.width * host.bounds.height) else { continue }
            return (item.view, local)
        }
        return nil
    }

    static func takesPointer(_ element: Element) -> Bool {
        let style = element.style
        guard !style.disabled else { return false }
        return element.kind == .button || style.onTap != nil || style.onLongPress != nil || style.onDoubleTap != nil ||
            style.onDrag != nil || style.onHover != nil || style.onPress != nil
    }

    static func admits(_ element: Element, in view: any LoomPageView, area: CGFloat) -> Bool {
        let frame = view.rect(of: element)
        let side = LoomPluginLimits.overlayInteractiveSide
        guard frame.width <= side, frame.height <= side, frame.width * frame.height > 0 else { return false }
        let covered = view.elements(where: takesPointer, limit: 64).reduce(CGFloat(0)) { total, other in
            let rect = view.rect(of: other)
            return total + max(0, rect.width) * max(0, rect.height)
        }
        guard covered <= area * LoomPluginLimits.overlayInteractiveCoverage, let surface = view.attachmentLayer(for: element) as? PlatformSurface else { return false }
        return admits(surface, within: view.platformHost?.compositingSurface)
    }

    static func admits(_ surface: PlatformSurface, within root: PlatformSurface?) -> Bool {
        var opacity: Float = 1
        var current: PlatformSurface? = surface
        while let item = current, item !== root {
            if !item.isShown || item.isMoving { return false }
            opacity *= item.shownOpacity
            current = item.parentSurface
        }
        guard opacity >= LoomPluginLimits.overlayInteractiveOpacity else { return false }
        var budget = 64
        return painted(surface, budget: &budget)
    }

    private static func painted(_ surface: PlatformSurface, budget: inout Int) -> Bool {
        guard budget > 0 else { return false }
        budget -= 1
        guard surface.isShown, surface.shownOpacity >= 0.05 else { return false }
        if surface.hasContents || surface.fillAlpha >= CGFloat(LoomPluginLimits.overlayInteractiveOpacity) { return true }
        return surface.childSurfaces.contains { painted($0, budget: &budget) }
    }

    func add(_ item: Item) {
        item.view.frame = host.bounds
        item.view.autoresizingMask = [.width, .height]
        item.view.acceptsFocus = false
        item.view.hideFromAccessibility()
        items.append(item)
        host.addSubview(item.view)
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
        let visible = host.platformWindow.map(windowVisible) ?? false
        host.isHidden = reduced || !masked
        setPaused(reduced || !visible)
    }

    private func setPaused(_ value: Bool) {
        guard paused != value else { return }
        paused = value
        if let slot = host.platformHost { compositor.setPaused(value, for: slot) }
    }

    private func observe() {
        windowWatch.watch(host.window)
        displayObservation = host.window == nil ? nil : Platform.current.accessibility.observeDisplayOptions { [weak self] in self?.updateActivity() }
        updateActivity()
    }
}

public struct LoomPluginOverlayPlacement {
    public let target: LoomPluginOverlayTarget
    public weak var container: PlatformHost?
    public let peer: LoomPluginPeer?
    public let payload: Value?

    public init(target: LoomPluginOverlayTarget, container: PlatformHost, peer: LoomPluginPeer? = nil, payload: Value? = nil) {
        self.target = target; self.container = container; self.peer = peer; self.payload = payload
    }
}

public final class LoomPluginOverlays {
    private final class Attachment {
        private(set) var placement: LoomPluginOverlayPlacement
        let view: LoomPluginOverlayView

        init(placement: LoomPluginOverlayPlacement, theme: LoomTheme) {
            self.placement = placement
            view = LoomPluginOverlayView(theme: theme)
        }

        func update(_ next: LoomPluginOverlayPlacement) {
            guard placement.peer != next.peer || placement.payload != next.payload else { return }
            placement = next
            let context = self.context
            for item in view.items { item.session.reinvoke(context) }
        }

        var context: LoomPluginContext { .overlay(placement.target, peer: placement.peer, payload: placement.payload) }
    }

    private let runtime: LoomPluginRuntime
    private let theme: () -> LoomTheme
    private let locale: () -> Locale
    private var attachments: [Attachment] = []
    private var contextPlacement: LoomPluginOverlayPlacement?
    var configure: ((LoomPluginOverlayView) -> Void)?
    public var visibleTargets: (() -> [LoomPluginOverlayPlacement])?

    public init(runtime: LoomPluginRuntime, theme: @escaping () -> LoomTheme, locale: @escaping () -> Locale = { .current }) {
        self.runtime = runtime; self.theme = theme; self.locale = locale
        runtime.composerLayoutChanged = { [weak self] in self?.excludeComposers() }
    }

    func excludeComposers() {
        for attachment in attachments {
            let view = attachment.view
            view.exclude(view.host.platformWindow.map { runtime.composerFrames(in: $0).map { view.host.convert($0, from: nil) } } ?? [])
        }
    }

    deinit { detachAll() }

    public func wants(_ target: LoomPluginOverlayTarget) -> Bool { !runtime.overlays(target).isEmpty }

    @discardableResult
    public func attach(_ target: LoomPluginOverlayTarget, peer: LoomPluginPeer? = nil, payload: Value? = nil, to container: PlatformHost) -> LoomPluginOverlayView? {
        removeAttachments { placement in
            guard let current = placement.container else { return true }
            return current === container && placement.target != target
        }
        let placement = LoomPluginOverlayPlacement(target: target, container: container, peer: peer, payload: payload.flatMap(Self.sanitized))
        let attachment: Attachment
        if let existing = attachments.first(where: { $0.placement.container === container }) {
            attachment = existing
            existing.update(placement)
        } else {
            attachment = Attachment(placement: placement, theme: theme())
            configure?(attachment.view)
            attachments.append(attachment)
        }
        sync(attachment)
        return attachment.view.isMounted ? attachment.view : nil
    }

    public func showContext(_ target: LoomPluginOverlayTarget?, peer: LoomPluginPeer?, in container: PlatformHost?) {
        if let previous = contextPlacement?.container, previous !== container { detach(from: previous) }
        guard let target, let container else { contextPlacement = nil; return }
        contextPlacement = LoomPluginOverlayPlacement(target: target, container: container, peer: peer)
        if wants(target) { attach(target, peer: peer, to: container) } else { detach(from: container) }
    }

    public func update(payload: Value?, for container: PlatformHost) {
        guard let attachment = attachments.first(where: { $0.placement.container === container }) else { return }
        let placement = attachment.placement
        attachment.update(.init(target: placement.target, container: container, peer: placement.peer, payload: payload.flatMap(Self.sanitized)))
    }

    public func detach(from container: PlatformHost) { removeAttachments { $0.container === container || $0.container == nil } }
    public func detachAll() { removeAttachments { _ in true } }

    public func refresh() {
        removeAttachments { $0.container?.hostWindow == nil }
        for placement in visibleTargets?() ?? [] {
            if let container = placement.container { attach(placement.target, peer: placement.peer, payload: placement.payload, to: container) }
        }
        if let placement = contextPlacement, let container = placement.container, container.hostWindow != nil {
            attach(placement.target, peer: placement.peer, to: container)
        }
        for attachment in attachments { sync(attachment) }
    }

    public func updateTheme() {
        let current = theme()
        for attachment in attachments {
            for item in attachment.view.items { item.view.update(theme: item.session.uiContext(theme: current)) }
        }
    }

    static func sanitized(_ value: Value) -> Value? {
        guard case let .record(record) = value else { return nil }
        var fields: [String: Value] = [:]
        for (key, item) in record where fields.count < LoomPluginLimits.overlayPayloadFields && LoomPluginManifest.identifier(key.lowercased()) {
            switch item {
            case let .string(text): fields[key] = .string(text.truncatedUTF8(LoomPluginLimits.overlayPayloadTextBytes))
            case .bool, .int: fields[key] = item
            case let .double(number) where number.isFinite: fields[key] = item
            default: continue
            }
        }
        return fields.isEmpty ? nil : .record(LoomRecord(fields))
    }

    private func removeAttachments(where predicate: (LoomPluginOverlayPlacement) -> Bool) {
        var removed: [Attachment] = []
        attachments.removeAll { attachment in
            guard predicate(attachment.placement) else { return false }
            removed.append(attachment)
            return true
        }
        for attachment in removed {
            attachment.view.cancelAll()
            attachment.view.unmount()
        }
    }

    private func sync(_ attachment: Attachment) {
        guard let container = attachment.placement.container else { return }
        let items = runtime.overlays(attachment.placement.target)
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
                if overlay.items.isEmpty { overlay.unmount() }
            }
            attachment.view.add(.init(key: key, session: session, view: view))
        }
        if attachment.view.items.isEmpty {
            attachment.view.unmount()
            return
        }
        attachment.view.mount(in: container)
        attachment.view.updateActivity()
        excludeComposers()
    }
}
