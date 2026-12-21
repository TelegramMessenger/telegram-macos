import PlatformServices
import AppKit
import LoomUI

public struct LoomPluginPanelPlacement: Codable, Equatable {
    public var frame: CGRect
    public var pinned: Bool
    public var collapsed: Bool
    public var docked: Bool

    public init(frame: CGRect, pinned: Bool = false, collapsed: Bool = false, docked: Bool = false) {
        self.frame = frame; self.pinned = pinned; self.collapsed = collapsed; self.docked = docked
    }

    static func fit(_ frame: CGRect, within screen: CGRect) -> CGRect {
        let w = frame.width.isFinite ? min(max(250, frame.width), min(1000, screen.width)) : 340
        let h = frame.height.isFinite ? min(max(200, frame.height), min(900, screen.height)) : 420
        let x = frame.minX.isFinite ? min(max(screen.minX, frame.minX), screen.maxX - w) : screen.midX - w / 2
        let y = frame.minY.isFinite ? min(max(screen.minY, frame.minY), screen.maxY - h) : screen.midY - h / 2
        return CGRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded())
    }
}

public final class LoomPluginPanels {
    public typealias Dock = (_ content: NSView?, _ peer: LoomPluginPeer?) -> Bool

    private weak var parent: NSWindow?
    private let theme: () -> LoomTheme
    private let localize: (String) -> String
    private let persistence: URL
    private let dock: Dock
    private var placements: [String: LoomPluginPanelPlacement]
    private var panels: [UUID: LoomPluginPanel] = [:]
    private var docked: UUID?

    public static func preparePlacements(at url: URL) throws -> [String: LoomPluginPanelPlacement] {
        try LoomPluginMetadata.readOptional([String: LoomPluginPanelPlacement].self, at: url, upTo: 256 << 10) ?? [:]
    }

    public init(parent: NSWindow, persistence: URL, theme: @escaping () -> LoomTheme,
                localize: @escaping (String) -> String = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) },
                placements: [String: LoomPluginPanelPlacement]? = nil, dock: @escaping Dock) {
        self.parent = parent; self.persistence = persistence; self.theme = theme; self.localize = localize; self.dock = dock
        self.placements = placements ?? (try? Self.preparePlacements(at: persistence)) ?? [:]
    }

    deinit { for panel in panels.values { panel.finish() } }

    @discardableResult
    public func open(_ contribution: LoomPluginContribution, session: LoomPluginSession, docked preferDock: Bool = false) throws -> UUID {
        guard panels.count < 12, let parent else { throw LoomPluginError.budget("Close a panel before opening another") }
        let key = contribution.pluginID + ":" + contribution.entryID
        let screen = parent.screen?.visibleFrame ?? parent.frame.insetBy(dx: -400, dy: -400)
        let fallback = CGRect(x: parent.frame.maxX - 360 - CGFloat(panels.count * 18),
                              y: parent.frame.maxY - 460 - CGFloat(panels.count * 18), width: 340, height: 420)
        var placement = placements[key] ?? LoomPluginPanelPlacement(frame: fallback)
        placement.frame = LoomPluginPanelPlacement.fit(placement.frame, within: screen)
        let frame = placement.frame
        guard let view = session.makeView(theme: theme(), frame: CGRect(x: 0, y: 0, width: frame.width, height: frame.height - 72)) else {
            throw LoomPluginError.unavailable("The plugin document could not be opened")
        }
        let panel = LoomPluginPanel(key: key, contribution: contribution, session: session,
                                    placement: placement, view: view, parent: parent, theme: theme(), localize: localize)
        panels[panel.id] = panel
        panel.onSave = { [weak self, weak panel] in if let panel { self?.save(panel) } }
        panel.onClose = { [weak self, weak panel] in if let panel { self?.close(panel.id) } }
        panel.onDock = { [weak self, weak panel] in if let panel { _ = self?.setDocked(panel.id, !panel.placement.docked) } }
        panel.onUndockDrag = { [weak self, weak panel] event in
            guard let panel, self?.setDocked(panel.id, false) == true else { return }
            let mouse = Platform.current.input.mouseLocation
            panel.window.setFrameTopLeftPoint(NSPoint(x: mouse.x - 80, y: mouse.y + 14))
            panel.window.performDrag(with: event)
        }
        panel.onDragEnded = { [weak self, weak panel] in if let panel { self?.endDrag(panel) } }
        session.onCancel = panel.onClose
        panel.placement.docked = false
        if preferDock || placement.docked {
            if setDocked(panel.id, true) { return panel.id }
        } else {
            panel.showFloating()
        }
        save(panel)
        return panel.id
    }

    public func setDocked(_ id: UUID, _ value: Bool) -> Bool {
        guard let panel = panels[id] else { return false }
        if panel.placement.docked == value { return true }
        if value {
            let previous = docked.flatMap { panels[$0] }
            panel.detachFloating()
            panel.placement.docked = true
            panel.updateChrome()
            guard dock(panel.body.root, panel.session.context.peer) else {
                panel.showFloating()
                return false
            }
            docked = id
            if let previous, previous !== panel {
                previous.showFloating()
                save(previous)
            }
        } else {
            guard dock(nil, nil) else { return false }
            docked = nil
            panel.showFloating()
        }
        save(panel)
        return true
    }

    public func updateTheme() {
        let theme = theme()
        for panel in panels.values { panel.body.retheme(theme, context: panel.session.uiContext(theme: theme)) }
    }

    public func close(_ id: UUID) {
        guard let panel = panels.removeValue(forKey: id) else { return }
        save(panel)
        if docked == id {
            docked = nil
            _ = dock(nil, nil)
        }
        panel.finish()
    }

    public func closeDocked() {
        if let docked { close(docked) }
    }

    public func retargetDocked(_ context: LoomPluginContext) -> Bool {
        guard let id = docked, let panel = panels[id], panel.session.active, panel.contribution.point == context.point else { return false }
        panel.session.reinvoke(context)
        return true
    }

    public func closeDocked(where matches: (LoomPluginContribution) -> Bool) -> Bool {
        guard let id = docked, let panel = panels[id], matches(panel.contribution) else { return false }
        close(id)
        return true
    }

    public func reinvokeIfOpen(_ contribution: LoomPluginContribution, context: LoomPluginContext) -> Bool {
        let key = contribution.pluginID + ":" + contribution.entryID
        guard let panel = panels.values.first(where: { $0.key == key && $0.session.active }) else { return false }
        panel.session.reinvoke(context)
        if !panel.placement.docked {
            panel.window.orderFront(nil)
        }
        return true
    }

    func openEntries(for pluginID: String) -> [(LoomPluginContribution, LoomPluginContext)] {
        panels.values.filter { $0.contribution.pluginID == pluginID }.map { ($0.contribution, $0.session.context) }
    }

    public func closeAll() {
        for id in Array(panels.keys) { close(id) }
    }

    public func closeAll(of pluginID: String) {
        for (id, panel) in panels where panel.contribution.pluginID == pluginID { close(id) }
    }

    public func removePlacements(plugin id: String) {
        placements = placements.filter { !$0.key.hasPrefix(id + ":") }
        persist()
    }

    private func save(_ panel: LoomPluginPanel) {
        if placements.count >= 384, placements[panel.key] == nil, let oldest = placements.keys.sorted().first {
            placements.removeValue(forKey: oldest)
        }
        placements[panel.key] = panel.placement
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: persistence.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(placements).write(to: persistence, options: .atomic)
        } catch { NSLog("Loom plugin panel placement could not be saved: %@", error.localizedDescription) }
    }

    private func endDrag(_ panel: LoomPluginPanel) {
        guard let parent, !panel.placement.docked else { return }
        let point = Platform.current.input.mouseLocation
        if parent.frame.contains(point), point.x >= parent.frame.maxX - 64, setDocked(panel.id, true) { return }
        guard let screen = panel.window.screen?.visibleFrame else { return }
        var frame = panel.placement.frame
        if abs(frame.minX - screen.minX) < 24 { frame.origin.x = screen.minX }
        if abs(screen.maxX - frame.maxX) < 24 { frame.origin.x = screen.maxX - frame.width }
        if abs(frame.minY - screen.minY) < 24 { frame.origin.y = screen.minY }
        if abs(screen.maxY - frame.maxY) < 24 { frame.origin.y = screen.maxY - frame.height }
        if frame != panel.placement.frame { panel.snap(frame) }
        save(panel)
    }
}

private final class LoomPluginPanel: NSObject, NSWindowDelegate {
    let id = UUID()
    let key: String
    let contribution: LoomPluginContribution
    let session: LoomPluginSession
    let window: NSPanel
    let body: PluginPanelBody
    var placement: LoomPluginPanelPlacement
    var onSave: (() -> Void)?
    var onDock: (() -> Void)?
    var onClose: (() -> Void)?
    var onUndockDrag: ((NSEvent) -> Void)?
    var onDragEnded: (() -> Void)?
    private weak var parent: NSWindow?
    private var saveWork: DispatchWorkItem?
    private var managingFrame = false
    private var dragging = false

    init(key: String, contribution: LoomPluginContribution, session: LoomPluginSession, placement: LoomPluginPanelPlacement,
         view: LoomView, parent: NSWindow, theme: LoomTheme, localize: @escaping (String) -> String) {
        self.key = key; self.contribution = contribution; self.session = session; self.placement = placement; self.parent = parent
        window = LoomPluginWindow(contentRect: placement.frame, styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        body = PluginPanelBody(view: view, session: session, title: contribution.title, author: session.manifest.name, theme: theme,
                               ownsHeader: session.manifest.extensions.first { $0.id == contribution.entryID }?.drawsOwnHeader == true,
                               localize: localize)
        super.init()
        window.delegate = self; window.title = session.manifest.name; window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 250, height: 44); window.maxSize = NSSize(width: 1000, height: 900); window.hidesOnDeactivate = false
        body.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case "pin": self.setPinned(!self.placement.pinned)
            case "collapse": self.setCollapsed(!self.placement.collapsed)
            case "dock": self.onDock?()
            case "close": self.onClose?()
            default: break
            }
        }
        body.onDrag = { [weak self] event in
            guard let self else { return }
            if self.placement.docked { self.onUndockDrag?(event) } else { self.window.performDrag(with: event) }
        }
    }

    private func withManagingFrame(_ body: () -> Void) {
        let previous = managingFrame
        managingFrame = true
        defer { managingFrame = previous }
        body()
    }

    func showFloating() {
        placement.docked = false
        managingFrame = true
        defer { managingFrame = false }
        body.root.removeFromSuperview()
        window.contentView = body.root
        setPinned(placement.pinned, persist: false)
        window.orderFront(nil)
    }

    func detachFloating() {
        window.parent?.removeChildWindow(window)
        window.contentView = nil
        window.orderOut(nil)
    }

    func finish() {
        saveWork?.cancel(); window.delegate = nil; detachFloating(); window.close(); session.onCancel = nil; session.cancel()
    }

    func setPinned(_ pinned: Bool, persist: Bool = true) {
        placement.pinned = pinned
        if !placement.docked {
            withManagingFrame {
                if pinned { window.parent?.removeChildWindow(window); window.level = .floating }
                else { window.level = .normal; if window.parent == nil { parent?.addChildWindow(window, ordered: .above) } }
                applyFrame()
            }
        }
        updateChrome()
        if persist { onSave?() }
    }

    func setCollapsed(_ collapsed: Bool) {
        placement.collapsed = collapsed
        if !placement.docked { applyFrame() }
        updateChrome(); onSave?()
    }

    func snap(_ frame: CGRect) { placement.frame = frame; applyFrame() }

    private func applyFrame() {
        withManagingFrame {
            var frame = placement.frame
            if placement.collapsed {
                let height = window.frameRect(forContentRect: CGRect(x: 0, y: 0, width: frame.width, height: 50)).height
                frame.origin.y = frame.maxY - height; frame.size.height = height
            }
            let minimum = window.contentRect(forFrameRect: CGRect(x: 0, y: 0, width: 250, height: 200)).size
            window.contentMinSize = NSSize(width: minimum.width, height: placement.collapsed ? 50 : minimum.height)
            window.setFrame(frame, display: true)
        }
    }

    func updateChrome() {
        body.update(pinned: placement.pinned, collapsed: placement.collapsed, docked: placement.docked)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { onClose?(); return false }
    func windowDidMove(_ notification: Notification) { frameChanged() }
    func windowDidResize(_ notification: Notification) { frameChanged() }
    func windowDidEndLiveResize(_ notification: Notification) { onSave?() }

    private func frameChanged() {
        guard !managingFrame, !placement.docked else { return }
        let frame = window.frame
        if placement.collapsed {
            placement.frame.origin = CGPoint(x: frame.minX, y: frame.maxY - placement.frame.height)
            placement.frame.size.width = frame.width
        } else {
            placement.frame = frame
        }
        dragging = dragging || Platform.current.input.pressedMouseButtons & 1 != 0
        scheduleSave()
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.dragging, Platform.current.input.pressedMouseButtons & 1 != 0 { self.scheduleSave(); return }
            if self.dragging {
                self.dragging = false
                self.onDragEnded?()
            } else {
                self.onSave?()
            }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
}

private final class PluginPanelBody {
    let root: LoomView
    var onDrag: ((NSEvent) -> Void)?
    private let view: LoomView
    private weak var session: LoomPluginSession?
    private let floating: LoomPluginFloatingChrome?
    private let localize: (String) -> String
    var onAction: ((String) -> Void)?

    init(view: LoomView, session: LoomPluginSession, title: String, author: String, theme: LoomTheme, ownsHeader: Bool,
         localize: @escaping (String) -> String) {
        self.view = view
        self.session = session
        self.localize = localize
        root = LoomPluginInterface.view("plugin.panel", theme: theme, state: [
            "title": .string(title), "author": .string(author), "ownsHeader": .bool(ownsHeader)
        ], size: .zero, localize: localize)
        root.backgroundToken = "clear"
        root.acceptsFocus = false
        floating = ownsHeader ? LoomPluginFloatingChrome(name: author, icon: "", theme: theme, leading: [], trailing: [],
                                                         localize: localize, images: nil) : nil
        root.addSubview(view)
        root.onHostLayout = { [weak self] in self?.layout() }
        root.onEmit = { [weak self] action, _ in self?.onAction?(action) }
        if let floating {
            let overlay = floating.host
            overlay.publish("draggable", .bool(true))
            overlay.claimsUnhandledHit = { [weak overlay, weak view] point in
                guard let overlay, let view, let band = overlay.element(id: "panelBand"), overlay.rect(of: band).contains(point) else { return false }
                if let strip = overlay.element(id: "panelStrip"), overlay.rect(of: strip).contains(point) { return true }
                return !view.hasControl(at: view.convert(point, from: overlay))
            }
            overlay.onHostScrollWheel = { [weak view] event in
                guard let view else { return false }
                view.scrollWheel(with: event)
                return true
            }
            root.addSubview(overlay)
            floating.onAction = { [weak self] action in self?.onAction?(action) }
            session.hostChrome = floating
        }
        let dragHost = floating?.host ?? root
        dragHost.onHostPrimaryPointer = { [weak self] event, point in
            guard event.type == .leftMouseDown, let self else { return false }
            if self.floating == nil {
                guard let title = self.root.element(id: "titleDrag"), self.root.rect(of: title).contains(point) else { return false }
            }
            self.onDrag?(event)
            return true
        }
    }

    func retheme(_ theme: LoomTheme, context: LoomUIContext) {
        view.update(theme: context)
        root.update(theme: LoomUIContext(theme: theme, localize: localize))
        floating?.retheme(theme)
    }

    func update(pinned: Bool, collapsed: Bool, docked: Bool) {
        root.publish(["pinned": .bool(pinned), "collapsed": .bool(collapsed), "docked": .bool(docked)])
        if let floating {
            var controls: [LoomPluginChromeControl] = docked ? [] : [
                .init(id: "pin", symbol: pinned ? "pin.fill" : "pin", label: localize(pinned ? "Plugins.Panel.Unpin" : "Plugins.Panel.Pin")),
                .init(id: "collapse", symbol: collapsed ? "chevron.down" : "chevron.up", label: localize(collapsed ? "Plugins.Panel.Expand" : "Plugins.Panel.Collapse"))
            ]
            controls.append(.init(id: "dock", symbol: docked ? "macwindow" : "sidebar.right", label: localize(docked ? "Plugins.Panel.Undock" : "Plugins.Panel.Dock")))
            if docked { controls.append(.init(id: "close", symbol: "xmark", label: localize("Plugins.Close"))) }
            floating.setControls(leading: [], trailing: controls)
        }
        root.needsLayout = true
    }

    private func layout() {
        root.updateNow()
        let content = root.element(id: "panelContent")
        view.isHidden = content == nil
        if let content { view.frame = root.rect(of: content) }
        if let floating {
            floating.host.frame = root.bounds
            floating.host.updateNow()
            session?.chromeInsetsChanged(floating.layout(width: root.bounds.width, leadingObstruction: 0))
        }
    }
}

class LoomPluginWindow: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard screen != nil || !Platform.current.screens.all.isEmpty else { return frameRect }
        return super.constrainFrameRect(frameRect, to: screen)
    }
}
