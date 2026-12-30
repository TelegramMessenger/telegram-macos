import Foundation
import LoomUI
import LoomCore
import PlatformServices

public struct LoomPluginPanelPlacement: Codable, Equatable {
    public var frame: CGRect
    public var pinned: Bool
    public var collapsed: Bool
    public var docked: Bool

    public init(frame: CGRect, pinned: Bool = false, collapsed: Bool = false, docked: Bool = false) {
        self.frame = frame; self.pinned = pinned; self.collapsed = collapsed; self.docked = docked
    }

    static func fit(_ frame: CGRect, within screen: CGRect,
                    configuration: LoomPluginManifest.Entry.WindowConfiguration? = nil) -> CGRect {
        let configuredMinWidth = CGFloat(configuration?.minWidth ?? 250)
        let configuredMinHeight = CGFloat(configuration?.minHeight ?? 200)
        let configuredMaxWidth = CGFloat(configuration?.maxWidth ?? 1000)
        let configuredMaxHeight = CGFloat(configuration?.maxHeight ?? 900)
        let minimumWidth = min(configuredMinWidth, screen.width)
        let minimumHeight = min(configuredMinHeight, screen.height)
        let maximumWidth = max(minimumWidth, min(configuredMaxWidth, screen.width))
        let maximumHeight = max(minimumHeight, min(configuredMaxHeight, screen.height))
        let fixed = configuration?.resizable == false ? configuration : nil
        let preferredWidth = fixed?.width.map { CGFloat($0) } ?? (frame.width.isFinite ? frame.width : CGFloat(configuration?.width ?? 340))
        let preferredHeight = fixed?.height.map { CGFloat($0) } ?? (frame.height.isFinite ? frame.height : CGFloat(configuration?.height ?? 420))
        let w = min(max(minimumWidth, preferredWidth), maximumWidth), h = min(max(minimumHeight, preferredHeight), maximumHeight)
        let x = frame.minX.isFinite ? min(max(screen.minX, frame.minX), screen.maxX - w) : screen.midX - w / 2
        let y = frame.minY.isFinite ? min(max(screen.minY, frame.minY), screen.maxY - h) : screen.midY - h / 2
        return CGRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded())
    }
}

public final class LoomPluginPanels {
    public typealias Dock = (_ content: LoomView?, _ peer: LoomPluginPeer?) -> Bool

    var makeWindow = Platform.current.application.makeAuxiliaryWindow
    private weak var parent: PlatformWindow?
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

    public init(parent: PlatformWindow, persistence: URL, theme: @escaping () -> LoomTheme,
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
        let home = parent.screenFrame(parent.frame), screen = parent.visibleScreenFrame.map(parent.screenFrame) ?? home.insetBy(dx: -400, dy: -400)
        let shift = CGFloat(panels.count * 18), size = CGSize(width: contribution.window?.width ?? 340, height: contribution.window?.height ?? 420)
        let fallback = CGRect(origin: CGPoint(x: home.maxX - size.width - shift, y: home.maxY - size.height - shift), size: size)
        var placement = placements[key] ?? LoomPluginPanelPlacement(frame: fallback)
        placement.frame = LoomPluginPanelPlacement.fit(placement.frame, within: screen, configuration: contribution.window)
        let frame = placement.frame
        guard let view = session.makeView(theme: theme(), frame: CGRect(x: 0, y: 0, width: frame.width, height: max(1, frame.height - 72))) else {
            throw LoomPluginError.unavailable("The plugin document could not be opened")
        }
        guard let window = makeWindow(.panel, parent.screenFrame(placement.frame), session.manifest.name) else {
            throw LoomPluginError.unavailable("The plugin panel could not be opened")
        }
        let panel = LoomPluginPanel(key: key, contribution: contribution, session: session, window: window,
                                    placement: placement, view: view, parent: parent, theme: theme(), localize: localize,
                                    configuration: contribution.window)
        panels[panel.id] = panel
        panel.onSave = { [weak self, weak panel] in if let panel { self?.save(panel) } }
        panel.onClose = { [weak self, weak panel] in if let panel { self?.close(panel.id) } }
        panel.onDock = { [weak self, weak panel] in if let panel { _ = self?.setDocked(panel.id, !panel.placement.docked) } }
        panel.onUndockDrag = { [weak self, weak panel] event in
            guard let panel, self?.setDocked(panel.id, false) == true else { return }
            let mouse = Platform.current.input.mouseLocation
            var frame = panel.window.frame
            frame.origin = CGPoint(x: mouse.x - 80, y: mouse.y + 14 - frame.height)
            panel.window.setFrame(frame)
            panel.window.drag(with: event)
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

    func windowAction(for session: LoomPluginSession, action: String, arguments: [Value]) {
        guard let panel = panels.values.first(where: { $0.session === session }), panel.session.active else { return }
        switch action {
        case "closeWindow": close(panel.id)
        case "minimizeWindow": panel.minimize(); save(panel)
        case "maximizeWindow": panel.maximize(); save(panel)
        case "restoreWindow": panel.restore(); save(panel)
        case "resizeWindow":
            guard arguments.count >= 2, let width = arguments[0].asDouble, let height = arguments[1].asDouble else { return }
            panel.resize(width: width, height: height); save(panel)
        default: break
        }
    }

    func windowState(for session: LoomPluginSession) -> Value {
        panels.values.first(where: { $0.session === session })?.windowState ?? .null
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
            panel.window.show(makingKey: false)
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
        if placements.count >= 384, placements[panel.key] == nil, let oldest = placements.keys.min() {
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
        guard let screen = panel.window.visibleScreenFrame.map(panel.window.screenFrame) else { return }
        var frame = panel.placement.frame
        if abs(frame.minX - screen.minX) < 24 { frame.origin.x = screen.minX }
        if abs(screen.maxX - frame.maxX) < 24 { frame.origin.x = screen.maxX - frame.width }
        if abs(frame.minY - screen.minY) < 24 { frame.origin.y = screen.minY }
        if abs(screen.maxY - frame.maxY) < 24 { frame.origin.y = screen.maxY - frame.height }
        if frame != panel.placement.frame { panel.snap(frame) }
        save(panel)
    }
}

private final class LoomPluginPanel {
    let id = UUID()
    let key: String
    let contribution: LoomPluginContribution
    let session: LoomPluginSession
    let window: PlatformAuxiliaryWindow
    let body: PluginPanelBody
    var placement: LoomPluginPanelPlacement
    let configuration: LoomPluginManifest.Entry.WindowConfiguration?
    var onSave: (() -> Void)?
    var onDock: (() -> Void)?
    var onClose: (() -> Void)?
    var onUndockDrag: ((PlatformInputEvent) -> Void)?
    var onDragEnded: (() -> Void)?
    private weak var parent: PlatformWindow?
    private var saveWork: DispatchWorkItem?
    private var managingFrame = false
    private var dragging = false
    private var restoredFrame: CGRect?
    private var maximized = false
    private var minimized = false

    init(key: String, contribution: LoomPluginContribution, session: LoomPluginSession, window: PlatformAuxiliaryWindow,
         placement: LoomPluginPanelPlacement, view: LoomView, parent: PlatformWindow, theme: LoomTheme,
         localize: @escaping (String) -> String, configuration: LoomPluginManifest.Entry.WindowConfiguration?) {
        self.key = key; self.contribution = contribution; self.session = session; self.window = window; self.placement = placement; self.parent = parent
        self.configuration = configuration
        body = PluginPanelBody(view: view, session: session, title: contribution.title, author: session.manifest.name, theme: theme,
                               ownsHeader: session.manifest.extensions.first { $0.id == contribution.entryID }?.drawsOwnHeader == true,
                               localize: localize)
        let minWidth = CGFloat(configuration?.minWidth ?? 250)
        let minHeight = CGFloat(configuration?.minHeight ?? 200)
        let maxWidth = CGFloat(configuration?.maxWidth ?? 1000)
        let maxHeight = CGFloat(configuration?.maxHeight ?? 900)
        let minimum = window.contentRect(forFrameRect: CGRect(x: 0, y: 0, width: minWidth, height: minHeight)).size
        let maximum = window.contentRect(forFrameRect: CGRect(x: 0, y: 0, width: maxWidth, height: maxHeight)).size
        window.minimumContentSize = minimum
        window.maximumContentSize = configuration?.resizable == false ? minimum : maximum
        window.onClose = { [weak self] in self?.onClose?() }
        window.onFrameChange = { [weak self] in self?.frameChanged() }
        window.onResizeEnd = { [weak self] in self?.onSave?() }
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
            if self.placement.docked { self.onUndockDrag?(event) } else { self.window.drag(with: event) }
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
        minimized = false
        managingFrame = true
        defer { managingFrame = false }
        body.root.removeFromSuperview()
        window.content = body.root.platformHost
        setPinned(placement.pinned, persist: false)
        window.show(makingKey: false)
        session.windowStateChanged(windowState)
    }

    func detachFloating() {
        window.owner = nil
        window.content = nil
        window.hide()
    }

    func finish() {
        saveWork?.cancel(); window.onClose = nil; window.onFrameChange = nil; window.onResizeEnd = nil; detachFloating(); window.close(); session.onCancel = nil; session.cancel()
    }

    var windowState: Value {
        .record([
            "width": .double(Double(window.frame.width)),
            "height": .double(Double(window.frame.height)),
            "minWidth": .double(Double(window.minimumContentSize.width)),
            "minHeight": .double(Double(window.minimumContentSize.height)),
            "maxWidth": .double(Double(window.maximumContentSize.width)),
            "maxHeight": .double(Double(window.maximumContentSize.height)),
            "maximized": .bool(maximized),
            "minimized": .bool(minimized),
            "focused": .bool(window.isKeyWindow),
            "visible": .bool(window.isVisible),
            "docked": .bool(placement.docked),
            "pinned": .bool(placement.pinned)
        ])
    }

    func minimize() {
        guard !placement.docked else { return }
        minimized = true
        window.hide()
        session.windowStateChanged(windowState)
    }

    func maximize() {
        guard !placement.docked, let screen = window.visibleScreenFrame.map(window.screenFrame) else { return }
        if !maximized { restoredFrame = window.screenFrame(window.frame) }
        maximized = true
        minimized = false
        placement.frame = LoomPluginPanelPlacement.fit(screen, within: screen, configuration: configuration)
        applyFrame()
        window.show(makingKey: false)
        session.windowStateChanged(windowState)
    }

    func restore() {
        guard !placement.docked else { return }
        if let restoredFrame {
            placement.frame = LoomPluginPanelPlacement.fit(restoredFrame, within: window.visibleScreenFrame.map(window.screenFrame) ?? restoredFrame, configuration: configuration)
        }
        restoredFrame = nil
        maximized = false
        minimized = false
        applyFrame()
        window.show(makingKey: false)
        session.windowStateChanged(windowState)
    }

    func resize(width: Double, height: Double) {
        guard !placement.docked, width.isFinite, height.isFinite else { return }
        let frame = window.screenFrame(CGRect(x: window.frame.minX, y: window.frame.minY, width: width, height: height))
        placement.frame = LoomPluginPanelPlacement.fit(frame, within: window.visibleScreenFrame.map(window.screenFrame) ?? frame, configuration: configuration)
        maximized = false
        minimized = false
        applyFrame()
        window.show(makingKey: false)
        session.windowStateChanged(windowState)
    }

    func setPinned(_ pinned: Bool, persist: Bool = true) {
        placement.pinned = pinned
        if !placement.docked {
            withManagingFrame {
                if pinned { window.owner = nil }
                window.isFloating = pinned
                if !pinned, window.owner == nil { window.owner = parent }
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
            let minimum = window.contentRect(forFrameRect: CGRect(x: 0, y: 0,
                                                                   width: configuration?.minWidth ?? 250,
                                                                   height: configuration?.minHeight ?? 200)).size
            window.minimumContentSize = CGSize(width: minimum.width, height: placement.collapsed ? 50 : minimum.height)
            window.setFrame(window.screenFrame(frame))
        }
    }

    func updateChrome() {
        body.update(pinned: placement.pinned, collapsed: placement.collapsed, docked: placement.docked)
    }

    private func frameChanged() {
        guard !managingFrame, !placement.docked else { return }
        let frame = window.screenFrame(window.frame)
        if placement.collapsed {
            placement.frame.origin = CGPoint(x: frame.minX, y: frame.maxY - placement.frame.height)
            placement.frame.size.width = frame.width
        } else {
            placement.frame = frame
        }
        dragging = dragging || Platform.current.input.pressedMouseButtons & 1 != 0
        scheduleSave()
        session.windowStateChanged(windowState)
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
    var onDrag: ((PlatformInputEvent) -> Void)?
    private let view: LoomView
    private weak var session: LoomPluginSession?
    private let floating: LoomPluginFloatingChrome?
    private let localize: (String) -> String
    private var isLayingOut = false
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
            guard let self, let event = event as? PlatformInputEvent ?? Platform.current.input.currentEvent, event.kind == .mouseDown else { return false }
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
        guard !isLayingOut else { return }
        isLayingOut = true
        defer { isLayingOut = false }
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
