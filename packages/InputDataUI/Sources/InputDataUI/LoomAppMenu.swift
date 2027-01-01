import ColorPalette; import PlatformServices
import Foundation
import Colors
import TelegramTheme
import LoomApp; import LoomCore
import LoomUI
@_exported import class LoomUI.LoomMenuPanel
@_exported import class LoomUI.SimpleLayer
@_exported import struct LoomUI.System
@_exported import class LoomUI.LoomMenuShadowLayer
@_exported import class LoomUI.LoomScreenFrames
@_exported import class LoomUI.LoomFrameLink
@_exported import class LoomUI.LoomMenuPresenter
import LoomTelegram
import TelegramUtils

public enum LoomAppMenuHooks {
    public static var customPresenter: ((LoomMenuHost, LoomMenuOptions) -> Bool)?
    public static var media: LoomNativeControlFactory?
    public static var hasIcon: (String) -> Bool = { _ in false }
    public static var images: ((PlatformHost) -> LoomImageSource?)?
    public static var context: ((TelegramPresentationTheme) -> LoomUIContext?)?
}

final class LoomAppMenuImages: LoomLayeredImageSource {
    private var images: [String: LoomPixelImage] = [:]
    private var names: [LoomImage: String] = [:]
    let fallback: LoomImageSource?
    private var sources: [LoomImageSource] = []

    init(fallback: LoomImageSource?) { self.fallback = fallback }

    func add(_ source: LoomImageSource) { if !sources.contains(where: { $0 === source }) { sources.append(source) } }

    func register(_ image: LoomImage, scale: CGFloat, size: CGSize) -> String? {
        if let name = names[image] { return name }
        guard let pixels = image.cgImage(scale: scale, size: size) else { return nil }
        let name = "menuimg:\(images.count + 1)"
        (images[name], names[image]) = (pixels, name)
        return name
    }

    func owns(_ name: String) -> Bool { images[name] != nil }
    func below(_ name: String) -> LoomImageSource? { sources.first { $0.handles(name) } ?? fallback }

    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}

public final class LoomAppMenu {
    public let menu: LoomMenuHost
    private let appearMode: LoomMenuPresenter.AppearMode
    private weak var presenter: LoomMenuPresenter?
    private var images = LoomAppMenuImages(fallback: nil)
    private var scale = System.backingScale
    private var drawables: [Int: Value] = [:]
    private(set) var items: [ContextMenuItem] = []
    private var ids: [ObjectIdentifier: Int] = [:]
    private var waitTimer: Timer?
    private var pendingMenus: [LoomMenuHost] = []

    public init(menu: LoomMenuHost, appearMode: LoomMenuPresenter.AppearMode = .click) { (self.menu, self.appearMode) = (menu, appearMode) }

    public static func presenter(for strip: PlatformHost) -> LoomMenuPresenter? {
        shownMenuPresenters.last { $0.topPanel?.view === strip }
    }

    public static var activeWindow: PlatformWindow? { shownMenuPresenters.last { !$0.isClosed }?.windows.first as? PlatformWindow }

    public func show(event: PlatformInputEvent, view: PlatformHost) {
        if !menu.items.isEmpty { return present(event: event, view: view) }
        menu.changed = { [weak self, weak view] menu in
            guard let self, let view, !menu.isShown, !menu.items.isEmpty else { return }
            self.stopWaiting()
            self.present(event: event, view: view)
        }
        waitTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { _ in self.stopWaiting() }
    }

    private func stopWaiting() { menu.changed = nil; waitTimer?.invalidate(); waitTimer = nil }

    private func present(event: PlatformInputEvent, view host: PlatformHost) {
        let menu = self.menu, options = menu.options
        let root = Platform.current.glass.enabled && appearMode == .click ? host.menuRoot : nil
        let explicit = root.flatMap { view -> CGRect? in
            if let frame = options.glassFrame, event.hostWindow === view.window, frame.contains(view.convert(event.locationInWindow, from: nil)) { return frame }
            return options.glassAnchor.flatMap { view.pageRect(id: $0) }
        }
        let button = explicit == nil && options.glassSource == nil ? root.flatMap { LoomMenuButton($0, event: event) } : nil
        let triggerFrame = explicit ?? button?.frame
        let view: PlatformHost = triggerFrame.flatMap { root?.popoverAnchor(frame: $0, slot: options.glassAnchor ?? "menu") } ?? host
        let stage = LoomMenuDocument.isStage(event.hostWindow ?? view.hostWindow)
        let currentTheme = stage ? darkAppearance : menu.presentation == theme.colors ? theme : theme.withUpdatedColors(menu.presentation)
        guard let document = LoomMenuDocument.document, let window = event.hostWindow ?? view.hostWindow,
              let base = LoomAppMenuHooks.context?(currentTheme) ?? InputDataUIHooks.loomEnvironment(currentTheme)?.refreshTheme() else {
            options.onClose?()
            return
        }
        (images, scale) = (LoomAppMenuImages(fallback: LoomAppMenuHooks.images?(view)), view.hostWindow?.backingScaleFactor ?? System.backingScale)
        let entries = self.entries(menu), surface = triggerFrame != nil ? root : Platform.current.glass.enabled ? options.glassSource : nil
        guard !entries.isEmpty else {
            options.onClose?()
            return
        }
        let images = self.images, fallback = LoomAppMenuHooks.media
        let media: LoomNativeControlFactory = { [weak self] element, changed in
            let source = element.style.image.split(separator: ":")
            guard source.first == "menuview" else { return fallback?(element, changed) }
            return Int(source[1]).flatMap { self?.items[$0].customImage }
        }
        let (presenter, measuredWidth) = LoomMenuDocument.presenter(entries, document: document, context: LoomSkinHost.typography(base), style: LoomMenuDocument.style(currentTheme.colors, stage: stage), followsTheme: options.presentation == nil && !stage, stage: stage, mode: appearMode, maxHeight: 600) { document, context, state in
            LoomView(document: document, context: context, initialState: state, images: images, media: media, trust: .app)
        }
        (presenter.name, presenter.rootSource) = (menu.name, menu)
        (presenter.bottomAnchor, presenter.betterInside) = (options.bottomAnchor, options.betterInside)
        (presenter.blocksParentInput, presenter.announceAccessibility) = (options.blocksParentInput, options.announceAccessibility ?? { $0.announceLayoutChange() })
        presenter.sidePanelWindow = options.sideWindow as? LoomHostWindow
        presenter.anchor(to: view)
        presenter.topPanel = options.topWindow.flatMap(LoomMenuOptions.topPanel)
        presenter.onEvent = { name, args in
            guard name == "menuRow", args.count >= 2, let id = args[0].asInt, self.items.indices.contains(id), let event = args[1].asString else { return false }
            return self.items[id].rowEvent(event, value: args.count > 2 ? args[2].asDouble : nil)
        }
        presenter.onLoadMore = { ($0 as? LoomMenuHost)?.loadMore?() }
        self.presenter = presenter
        var trigger = event
        if surface != nil { presenter.anchorRect = window.convertToScreen(view.rect(view.bounds, toHost: nil)) }
        if let offset = surface == nil || options.glassFrame != nil ? options.trailingAnchor : .zero {
            let above = surface != nil && options.bottomAnchor
            let inset = above ? view.bounds.width - 18 + LoomMenuSurface.inset : measuredWidth() + LoomMenuSurface.inset - 18 - offset.x
            let x = LoomPlatformView.interfaceRightToLeft ? view.bounds.minX + inset : view.bounds.maxX - inset
            let point = view.point(CGPoint(x: x, y: above ? view.bounds.maxY : view.bounds.minY + offset.y), toHost: nil)
            trigger = Platform.current.input.pointerEvent(.mouseDown, at: point, in: window) ?? event
            presenter.staysAtTrigger = true
        }
        guard presenter.bindAndShow(
            event: trigger, entries: entries, window: window, surface: surface, glassAnchor: options.glassAnchor, button: button,
            onShow: { menu.isShown = true; menu.options.onShow?() },
            onClose: { menu.isShown = false; menu.options.onClose?(); self.closeSideWindow() },
            shouldPick: { self.items[$0].handler != nil },
            onPick: { self.pick($0) },
            onHover: { self.items[$0].hover?() }
        ), let frame = presenter.menuFrame else { return }
        presentSideWindow(menu: frame, parent: window)
    }

    func pick(_ id: Int) {
        guard items[id].isEnabled, !items[id].isHidden else { return }
        items[id].handler?()
    }

    private func presentSideWindow(menu frame: NSRect, parent: PlatformWindow) {
        guard let side = menu.options.sideWindow as? HandlerWindow, let visible = parent.visibleScreenFrame else { return }
        let size = side.frame.size
        var origin = NSPoint(x: frame.maxX - 14, y: frame.maxY - 12 - size.height)
        if origin.x + size.width > visible.maxX { origin.x = frame.minX + 14 - size.width }
        origin.y = max(visible.minY, min(origin.y, visible.maxY - size.height))
        side.place(NSRect(origin: origin, size: size), below: presenter?.windows.first)
        LoomKeyframePlayer.host.play("menuSideShow", [.double(Double(size.width)), .double(Double(size.height)), .bool(origin.x < frame.minX)], [.play("menu.side", on: (side.contentHost as? LoomPlatformView)?.layer, flippedParent: side.contentHost?.parentHost?.isFlipped ?? false)])
    }

    private func closeSideWindow() {
        guard let window = menu.options.sideWindow as? HandlerWindow, let view = window.contentHost as? LoomPlatformView else { return }
        LoomKeyframePlayer.host.play("menuSideHide", [], [.hold("menu.side", on: view.layer, flippedParent: view.superview?.isFlipped ?? false)]) { [weak view, weak window] in
            view?.removeFromSuperview()
            window?.orderOut(nil)
        }
    }

    private func scheduleRefresh(_ menu: LoomMenuHost) {
        guard !pendingMenus.contains(where: { $0 === menu }) else { return }
        pendingMenus.append(menu)
        guard pendingMenus.count == 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self else { return }
            defer { self.pendingMenus = [] }
            guard let presenter = self.presenter, !presenter.isClosed else { return }
            var next = 0
            while next < self.pendingMenus.count {
                let menu = self.pendingMenus[next], entries = self.entries(menu)
                next += 1
                presenter.update(source: menu, entries: entries)
                guard menu !== self.menu, !presenter.updateSubmenu(source: menu, entries: entries), let parent = menu.supermenu,
                      !self.pendingMenus.contains(where: { $0 === parent }) else { continue }
                self.pendingMenus.append(parent)
            }
        }
    }

    func entries(_ menu: LoomMenuHost) -> [LoomMenuEntry] {
        menu.changed = { [weak self] in self?.scheduleRefresh($0) }
        return LoomMenuEntry.purify(menu.items.filter { !$0.isHidden }.map(entry))
    }

    private func entry(_ item: ContextMenuItem) -> LoomMenuEntry {
        guard !item.isSeparatorItem else { return item.entry }
        let id = ids[ObjectIdentifier(item)] ?? items.count, size = CGSize(width: 18, height: 18)
        if id == items.count {
            items.append(item)
            ids[ObjectIdentifier(item)] = id
            if let source = (item as? LoomMenuHostItem)?.images { images.add(source) }
        }
        let key = LoomMenuNavigation.returnKeyEquivalent(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask) ?? item.keyEquivalentValue.rawValue
        var row = LoomMenuItem(title: item.titleSpans.map(LoomSpans.plainText) ?? item.title, reply: .int(id), destructive: item.destructive, icon: item.itemImage, checked: item.state == .on,
                               spans: item.titleSpans ?? .null, hovers: item.hover != nil, enabled: item.isEnabled, key: key, wrap: item.removeTail ? 0 : Int(item.overrideWidth ?? 0))
        row.display = ["full": true, "tail": .bool(item.removeTail), "locked": .bool(item.locked), "more": .bool(item.documentSubmenu != nil)]
        if item.titleSpans == nil, item.title.contains("**") || item.title.contains("](") { row.display["markdown"] = true }
        if let slot = item.customImage {
            let frame = slot.view.frame.size
            drawables[id] = drawables[id] ?? ["source": .string("menuview:\(id)"), "width": .double(Double(frame.width)), "height": .double(Double(frame.height))]
            row.display["drawable"] = drawables[id]
        } else if let name = item.templateImage.flatMap({ images.register($0, scale: scale, size: size) }) {
            row.display["drawable"] = ["image": .string(name), "tint": true, "width": 18, "height": 18]
        }
        row.display["image"] = item.image.flatMap { images.register($0, scale: scale, size: size) }.map(Value.string)
        row.display["checkImage"] = item.stateOnImage.flatMap { images.register($0, scale: scale, size: $0.size) }.map(Value.string)
        for (name, value) in item.rowFields { row.display[name] = value as? Value }
        var entry = LoomMenuDocument.entry(row, pick: id, hasIcon: LoomAppMenuHooks.hasIcon)
        entry.inert = row.display["inert"]?.isTruthy == true
        guard let submenu = item.documentSubmenu else { return entry }
        (entry.source, entry.picksWithSubmenu, entry.submenu) = (submenu, item.handler != nil, entries(submenu))
        if entry.submenu.isEmpty {
            entry.loadSubmenu = { [weak self, weak submenu] done in
                guard let submenu else { return done([]) }
                submenu.load { [weak self, weak submenu] in done(submenu.flatMap { self?.entries($0) } ?? []) }
            }
        }
        return entry
    }
}

private(set) var shownMenuPresenters: [LoomMenuPresenter] = []

extension LoomMenuPresenter {
    private static func pickId(of entry: LoomMenuEntry) -> Int? {
        guard case let .record(fields) = entry.data else { return nil }
        return fields["pick"]?.asInt
    }

    func bindAndShow(event: PlatformInputEvent, entries: [LoomMenuEntry] = [], window: PlatformWindow?, surface: (any LoomPageView)? = nil, glassAnchor: String? = nil, button: LoomMenuButton? = nil, onShow: (() -> Void)? = nil, onClose: (() -> Void)? = nil, shouldPick: @escaping (Int) -> Bool, onPick: @escaping (Int) -> Void, onHover: ((Int) -> Void)? = nil) -> Bool {
        guard let anchor = morphOwner else { return false }
        self.onShow = { [weak anchor] in (anchor as? LoomPresentationHost)?.setAccessibilitySelected(true); onShow?() }
        shownMenuPresenters.append(self)
        self.onClose = { [weak self, weak anchor] in
            (anchor as? LoomPresentationHost)?.setAccessibilitySelected(false)
            onClose?()
            DispatchQueue.main.async { shownMenuPresenters.removeAll { $0 === self } }
        }
        self.shouldPick = { _, entry in Self.pickId(of: entry).map(shouldPick) ?? false }
        self.onPick = { [weak self] _ in self?.pickedRow.flatMap { Self.pickId(of: $0.entry) }.map(onPick) }
        self.onHover = onHover.map { hover in { _, entry in Self.pickId(of: entry).map(hover) } }
        Platform.current.cursor.set(.arrow)
        routeKeyboardThroughParent(window, entries)
        let motion = LoomMenuPanel.motion, morph = surface != nil && anchorRect != nil
        weak var menuView: LoomView?
        if morph {
            onLevel = { [weak self, configure = onLevel] view, level in configure?(view, level); if level === self?.rootSource { menuView = view } }
            LoomMenuPanel.motion = LoomMenuMotion(show: 0, hide: motion?.hide)
        }
        if let event = event.loomEvent { show(event: event, from: anchor) }
        if morph { LoomMenuPanel.motion = motion }
        if let surface, let menuView, !isClosed { presentSurface(in: surface, anchor: glassAnchor, buttonSource: button, view: menuView) }
        if menuFrame == nil {
            LoomModalMorphContext.clearOwner(anchor)
            shownMenuPresenters.removeAll { $0 === self }
        }
        return menuFrame != nil
    }

    func routeKeyboardThroughParent(_ parent: PlatformWindow?, _ entries: [LoomMenuEntry]) {
        guard !blocksParentInput, let window = parent as? HandlerWindow else { return }
        usesWindowKeyboardRouting = true
        let onShow = self.onShow, onClose = self.onClose
        self.onShow = { [weak self, weak window] in
            if let self, let window {
                let handle: (PlatformInputEvent) -> KeyHandlerResult = { [weak self] event in
                    guard let self, !self.isClosed else { return .rejected }
                    self.handleKeyDown(event)
                    return .invoked
                }
                window.set(.All, nil, with: self, priority: .modal, handle)
                window.set(.All, nil, with: self, priority: .supreme) { event in event.keyPress == 53 || event.loomEvent.flatMap(LoomMenuNavigation.keyEquivalent(for:)).map { key in entries.contains { $0.key == key } } == true ? handle(event) : .rejected }
                window.set(.Tab, nil, with: self, priority: .supreme) { $0.modifiers.contains(.control) ? .rejected : handle($0) }
                window.set(copyHandler: { [weak self] in self?.invokeKeyEquivalent("⌘C") }, with: self)
            }
            onShow?()
        }
        self.onClose = { [weak self, weak window] in
            if let self { window?.removeAllHandlers(for: self) }
            onClose?()
        }
    }
}
