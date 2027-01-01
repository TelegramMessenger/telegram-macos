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

public final class LoomMenuLayerAccessory {
    fileprivate static let prefix = "menulayer:"
    fileprivate let source = prefix + UUID().uuidString
    fileprivate let size: CGSize
    fileprivate let make: () -> LoomHostedLayer
    public init(size: CGSize, make: @escaping () -> LoomHostedLayer) { (self.size, self.make) = (size, make) }
}

final class LoomAppMenuImages: LoomLayeredImageSource {
    private var images: [String: LoomPixelImage] = [:]
    private var ids: [ObjectIdentifier: String] = [:]
    let fallback: LoomImageSource?
    private var sources: [LoomImageSource] = []

    init(fallback: LoomImageSource?) { self.fallback = fallback }

    func add(_ source: LoomImageSource) { if !sources.contains(where: { $0 === source }) { sources.append(source) } }

    func register(_ image: LoomPixelImage) -> String {
        let id = ObjectIdentifier(image)
        if let existing = ids[id], images[existing] === image { return existing }
        let name = "menuimg:\(images.count + 1)"
        (images[name], ids[id]) = (image, name)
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
    private static var shown: [LoomAppMenu] = []

    public let menu: LoomMenuHost
    private let appearMode: LoomMenuPresenter.AppearMode
    private var presenter: LoomMenuPresenter?
    private weak var anchor: PlatformHost?
    private var images: LoomAppMenuImages
    private var handlers: [Int: () -> Void] = [:], hovers: [Int: () -> Void] = [:]
    private var views: [String: LoomViewSlot] = [:]
    private var accessoryLayers: [String: LoomMenuLayerAccessory] = [:]
    private struct ImageCacheKey: Hashable { let image: LoomImage, size: CGSize?, scale: CGFloat, color: UInt32? }

    private var rowItems: [Int: ContextMenuItem] = [:]
    private var imageNames: [ImageCacheKey: (name: String, width: CGFloat)] = [:]
    private var rows: [ObjectIdentifier: (key: String, size: CGSize)] = [:]
    private var counter = 0
    private var waitTimer: Timer?
    private var pendingMenus: [LoomMenuHost] = []

    public init(menu: LoomMenuHost, appearMode: LoomMenuPresenter.AppearMode = .click) {
        (self.menu, self.appearMode, images) = (menu, appearMode, LoomAppMenuImages(fallback: nil))
    }

    deinit { waitTimer?.invalidate() }

    public static func presenter(for strip: PlatformHost) -> LoomMenuPresenter? {
        shown.last { $0.presenter?.topPanel?.view === strip }?.presenter
            ?? shownMenuPresenters.last { $0.topPanel?.view === strip }
    }

    public static var activeWindow: PlatformWindow? { shown.last { $0.presenter?.isClosed == false }?.presenter?.windows.first as? PlatformWindow }

    public func show(event: PlatformInputEvent, view: PlatformHost) {
        if !menu.items.isEmpty { return present(event: event, view: view) }
        LoomAppMenu.shown.append(self)
        menu.changed = { [weak self, weak view] menu in
            guard let self, let view, !menu.isShown, !menu.items.isEmpty else { return }
            self.stopWaiting()
            self.present(event: event, view: view)
        }
        waitTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
            self?.stopWaiting()
            self?.forget()
        }
    }

    private func stopWaiting() { menu.changed = nil; waitTimer?.invalidate(); waitTimer = nil }

    private func present(event: PlatformInputEvent, view host: PlatformHost) {
        let menu = self.menu
        let root = Platform.current.glass.enabled && appearMode == .click ? host.menuRoot : nil
        let explicit = root.flatMap { view -> CGRect? in
            if let frame = menu.options.glassFrame, event.hostWindow === view.window, frame.contains(view.convert(event.locationInWindow, from: nil)) { return frame }
            return menu.options.glassAnchor.flatMap { view.pageRect(id: $0) }
        }
        let button = explicit == nil && menu.options.glassSource == nil ? root.flatMap { LoomMenuButton($0, event: event) } : nil
        let triggerFrame = explicit ?? button?.frame
        let view: PlatformHost = triggerFrame.flatMap { root?.popoverAnchor(frame: $0, slot: menu.options.glassAnchor ?? "menu") } ?? host
        let currentTheme = menu.presentation == theme.colors ? theme : theme.withUpdatedColors(menu.presentation)
        guard let document = LoomMenuDocument.document, let window = event.hostWindow ?? view.hostWindow,
              let base = LoomAppMenuHooks.context?(currentTheme) ?? InputDataUIHooks.loomEnvironment(currentTheme)?.refreshTheme() else { return forget() }
        (anchor, images) = (view, LoomAppMenuImages(fallback: LoomAppMenuHooks.images?(view)))
        let entries = self.entries(menu), surface = triggerFrame != nil ? root : Platform.current.glass.enabled ? menu.options.glassSource : nil
        guard !entries.isEmpty else { return forget() }
        let images = self.images, media = mediaFactory()
        let layers: LoomHostedLayerFactory = { [weak self] in self?.accessoryLayers[$0.style.image]?.make() }
        let (presenter, measuredWidth) = LoomMenuDocument.presenter(entries, document: document, context: LoomSkinHost.typography(base), style: LoomMenuDocument.style(menu.presentation), followsTheme: menu.options.presentation == nil, mode: appearMode, maxHeight: 600) { document, context, state in
            let content = LoomView(document: document, context: context, initialState: state, images: images, media: media, layers: layers, trust: .app, rendersInitially: false)
            content.hostedLayerFilter = { $0.style.image.hasPrefix(LoomMenuLayerAccessory.prefix) }
            content.updateNow()
            return content
        }
        (presenter.name, presenter.rootSource) = (menu.name, menu)
        (presenter.bottomAnchor, presenter.betterInside) = (menu.options.bottomAnchor, menu.options.betterInside)
        presenter.sidePanelWindow = menu.options.sideWindow as? LoomHostWindow
        presenter.anchor(to: view)
        presenter.topPanel = menu.options.topWindow.flatMap(LoomMenuOptions.topPanel)
        presenter.onEvent = { [weak self] name, args in
            guard let self, name == "menuRow", args.count >= 2, let id = args[0].asInt, let item = self.rowItems[id], let event = args[1].asString else { return false }
            return item.rowEvent(event, value: args.count > 2 ? LoomAppMenu.any(args[2]) : nil)
        }
        presenter.onLoadMore = { ($0 as? LoomMenuHost)?.loadMore?() }
        presenter.announceAccessibility = { $0.announceLayoutChange() }
        self.presenter = presenter
        forget()
        LoomAppMenu.shown.append(self)
        var trigger = event
        if surface != nil { presenter.anchorRect = window.convertToScreen(view.rect(view.bounds, toHost: nil)) }
        if let offset = surface == nil || menu.options.glassFrame != nil ? menu.options.trailingAnchor : .zero {
            let above = surface != nil && menu.options.bottomAnchor
            let inset = above ? view.bounds.width - 18 + LoomMenuSurface.inset : measuredWidth() + LoomMenuSurface.inset - 18 - offset.x
            let x = LoomView.interfaceRightToLeft ? view.bounds.minX + inset : view.bounds.maxX - inset
            let point = view.point(CGPoint(x: x, y: above ? view.bounds.maxY : view.bounds.minY + offset.y), toHost: nil)
            trigger = Platform.current.input.pointerEvent(.mouseDown, at: point, in: window) ?? event
            presenter.staysAtTrigger = true
        }
        guard presenter.bindAndShow(
            event: trigger, entries: entries, window: window, surface: surface, glassAnchor: menu.options.glassAnchor, button: button,
            onShow: { menu.isShown = true; menu.options.onShow?() },
            onClose: { [weak self] in menu.isShown = false; menu.options.onClose?(); self?.closeSideWindow() },
            onCleanup: { [weak self] in self?.forget() },
            shouldPick: { [weak self] id in self?.handlers[id] != nil },
            onPick: { [weak self] id in self?.handlers[id]?() },
            onHover: { [weak self] id in self?.hovers[id]?() }
        ), let frame = presenter.menuFrame else { return forget() }
        presentSideWindow(menu: frame, parent: window)
    }

    private func forget() { LoomAppMenu.shown.removeAll { $0 === self } }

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

    private func nextId() -> Int { counter += 1; return counter }

    private func mediaFactory() -> LoomNativeControlFactory {
        let fallback = LoomAppMenuHooks.media
        return { [weak self] element, changed in
            let source = element.style.image
            guard source.hasPrefix("menuview:") else { return fallback?(element, changed) }
            return self?.views[source.hasSuffix(":hot") ? String(source.dropLast(4)) : source]
        }
    }

    private func observe(_ menu: LoomMenuHost) { menu.changed = { [weak self] in self?.scheduleRefresh($0) } }

    private func scheduleRefresh(_ menu: LoomMenuHost) {
        guard !pendingMenus.contains(where: { $0 === menu }) else { return }
        pendingMenus.append(menu)
        guard pendingMenus.count == 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self else { return }
            let menus = self.pendingMenus
            self.pendingMenus = []
            guard let presenter = self.presenter, !presenter.isClosed else { return }
            var visited = Set<ObjectIdentifier>(), rebuildRoot = false
            for menu in menus where visited.insert(ObjectIdentifier(menu)).inserted {
                let entries = LoomMenuDocument.skinned(self.entries(menu))
                presenter.update(source: menu, entries: entries)
                if menu !== self.menu, !presenter.updateSubmenu(source: menu, entries: entries) {
                    var current = menu.supermenu
                    while let level = current, visited.insert(ObjectIdentifier(level)).inserted {
                        presenter.update(source: level, entries: LoomMenuDocument.skinned(self.entries(level)))
                        current = level.supermenu
                    }
                    rebuildRoot = true
                }
            }
            if rebuildRoot, visited.insert(ObjectIdentifier(self.menu)).inserted {
                presenter.update(source: self.menu, entries: LoomMenuDocument.skinned(self.entries(self.menu)))
            }
        }
    }

    func entries(_ menu: LoomMenuHost) -> [LoomMenuEntry] {
        observe(menu)
        return LoomMenuEntry.purify(menu.items.compactMap { $0.isHidden ? nil : $0.isSeparatorItem ? $0.entry : plainEntry($0, presentation: menu.presentation) })
    }

    private func image(_ image: LoomImage, size: CGSize) -> String? {
        let scale = anchor?.hostWindow?.backingScaleFactor ?? System.backingScale
        return cachedImage(ImageCacheKey(image: image, size: CGSize(width: size.width.rounded(), height: size.height.rounded()), scale: scale, color: nil)) {
            image.cgImage(scale: scale, size: size)
        }?.name
    }

    private func tintedImage(_ image: LoomImage, color: PlatformColor) -> (name: String, width: CGFloat) {
        cachedImage(ImageCacheKey(image: image, size: nil, scale: 1, color: color.argb)) { image.precomposed(color) } ?? ("", 0)
    }

    private func cachedImage(_ key: ImageCacheKey, make: () -> LoomPixelImage?) -> (name: String, width: CGFloat)? {
        if let cached = imageNames[key] { return cached }
        guard let image = make() else { return nil }
        let entry = (images.register(image), image.backingSize.width)
        imageNames[key] = entry
        return entry
    }

    private func titleValue(_ item: ContextMenuItem, presentation: ColorPalette, color: PlatformColor) -> (title: String, spans: Value?) {
        if let spans = item.titleSpans { return (LoomSpans.plainText(spans), spans) }
        let title = item.title
        guard title.contains("**") || title.contains("](") || title.contains("__") else { return (title, nil) }
        var parts: [Value] = []
        LoomMarkdown.forEachLinkRun(title, keepUnmatchedBrackets: false) { parts.append(.record(["text": .string($0), "link": .bool($1 != nil)])) }
        let spans = LoomMenuHost.rows("ui.menu", bundle: .module, data: .record(["parts": .list(parts), "ink": .string(LoomContextMenuRecords.hex(color)), "accent": .string(LoomContextMenuRecords.hex(presentation.accentIcon))]), handler: "linkedTitle")
        return (LoomSpans.plainText(spans), spans)
    }

    private func plainEntry(_ item: ContextMenuItem, presentation: ColorPalette) -> LoomMenuEntry {
        if let source = (item as? LoomMenuHostImages)?.menuImages { images.add(source) }
        let color = item.isEnabled ? (item.destructive ? presentation.redUI : presentation.text) : presentation.grayText.withAlphaComponent(0.75)
        let (title, spans) = titleValue(item, presentation: presentation, color: color)
        var fields: [String: Value] = ["title": .string(title), "full": .bool(true), "destructive": .bool(item.destructive), "checked": .bool(item.state == .on)]
        if let spans { fields["spans"] = spans }
        if !item.isEnabled { fields["enabled"] = .bool(false) }
        let returnKey = LoomMenuNavigation.returnKeyEquivalent(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
        let key = returnKey ?? item.keyEquivalentValue.rawValue
        if !key.isEmpty { fields["key"] = .string(key) }
        if !item.removeTail { fields["wrap"] = .int(Int(item.overrideWidth ?? 300)) }
        if let custom = item.customImage {
            fields["drawable"] = value(custom)
        } else if let name = item.itemImage, LoomAppMenuHooks.hasIcon(name) {
            fields["lottie"] = .string(name)
        } else if let template = item.templateImage {
            fields["drawable"] = .record(["image": .string(tintedImage(template, color: color).name), "width": .int(18), "height": .int(18)])
        } else if let image = item.image, let name = self.image(image, size: NSSize(width: 18, height: 18)) {
            fields["image"] = .string(name)
        }
        if item.state == .on, let stateOn = item.stateOnImage { fields["checkImage"] = .string(tintedImage(stateOn, color: color).name) }
        if item.locked {
            if let lock = item.lockImage, let name = image(lock, size: lock.size) {
                fields["lock"] = .string(name)
                fields["lockWidth"] = .double(Double(lock.size.width))
            } else if let lock = TelegramVectorIcons.named("Icon_EmojiLock") {
                let tinted = tintedImage(lock, color: item.isEnabled ? presentation.text : presentation.grayText.withAlphaComponent(0.75))
                fields["lock"] = .string(tinted.name)
                fields["lockWidth"] = .double(Double(tinted.width))
            }
        }
        let id = nextId()
        fields["pick"] = .int(id)
        if let handler = item.handler {
            handlers[id] = { [item] in
                guard item.isEnabled, !item.isHidden else { return }
                if returnKey != nil, let event = Platform.current.input.currentEvent, event.kind == .keyDown,
                   event.keyPress == 36 || event.keyPress == 76, !event.modifiers.intersection([.command, .shift, .option, .control]).isEmpty {
                    let current = LoomMenuNavigation.returnKeyEquivalent(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
                    guard current != nil, current == LoomMenuNavigation.returnKeyEquivalent(key: item.keyEquivalent, modifiers: .init(rawValue: event.modifiers.rawValue)) else { return }
                }
                handler()
            }
        }
        hovers[id] = item.hover
        let extra = item.rowFields
        if !extra.isEmpty { rowItems[id] = item }
        for (key, value) in extra { fields[key] = self.value(value) }
        var entry = item.entry
        (entry.key, entry.hovers) = (key, item.hover != nil)
        attachSubmenu(item, to: &entry, fields: &fields)
        if entry.hasSubmenu { entry.picksWithSubmenu = handlers[id] != nil }
        if fields["inert"] == .bool(true) { entry.inert = true }
        entry.data = .record(LoomRecord(fields))
        return entry
    }

    private func value(_ any: Any) -> Value {
        switch any {
        case let value as Value: return value
        case let value as String: return .string(value)
        case let value as Bool: return .bool(value)
        case let value as Int: return .int(value)
        case let value as Int32: return .int(Int(value))
        case let value as Double: return .double(value)
        case let value as CGFloat: return .double(Double(value))
        case let value as PlatformColor: return .string(LoomContextMenuRecords.hex(value))
        case let value as LoomImage: return .string(image(value, size: value.size) ?? "")
        case let value as LoomMenuLayerAccessory:
            accessoryLayers[value.source] = value
            return .record(["source": .string(value.source), "width": .double(Double(value.size.width)), "height": .double(Double(value.size.height))])
        case let slot as LoomViewSlot:
            let id = ObjectIdentifier(slot)
            let (key, size) = rows[id] ?? ("menuview:\(nextId())", slot.view.frame.size)
            rows[id] = (key, size)
            views[key] = slot
            return .record(["source": .string(key), "width": .double(Double(size.width)), "height": .double(Double(size.height))])
        case let value as [Any]: return .list(value.map { self.value($0) })
        case let value as [String: Any]:
            var fields = value.mapValues { self.value($0) }
            let hostedKey = value["view"] is LoomViewSlot ? "view" : value["layer"] is LoomMenuLayerAccessory ? "layer" : nil
            if let hostedKey, case let .record(record)? = fields.removeValue(forKey: hostedKey) {
                for key in ["source", "width", "height"] { fields[key] = record[key] }
            }
            return .record(LoomRecord(fields))
        default:
            return Self.image(any).map { .string(images.register($0)) } ?? .null
        }
    }

    private static func image(_ any: Any) -> LoomPixelImage? {
        #if canImport(CoreGraphics)
        return CFGetTypeID(any as CFTypeRef) == LoomPixelImage.typeID ? (any as! LoomPixelImage) : nil
        #else
        return any as? LoomPixelImage
        #endif
    }

    static func any(_ value: Value) -> Any? {
        switch value {
        case let .bool(v): return v
        case let .int(v): return v
        case let .double(v): return v
        case let .string(v): return v
        case let .list(v): return v.map { any($0) as Any }
        default: return nil
        }
    }

    private func attachSubmenu(_ item: ContextMenuItem, to entry: inout LoomMenuEntry, fields: inout [String: Value]) {
        guard let submenu = item.documentSubmenu else { return }
        fields["more"] = .bool(true)
        entry.source = submenu
        if !submenu.items.isEmpty {
            entry.submenu = entries(submenu)
            if entry.submenu.isEmpty { entry.loadSubmenu = { $0([]) } }
            return
        }
        observe(submenu)
        entry.loadSubmenu = { [weak self, weak submenu] done in
            guard let submenu else { return done([]) }
            if submenu.asyncItemsProvider == nil && submenu.loaded == nil { return done(self?.entries(submenu) ?? []) }
            submenu.loaded = { [weak self, weak submenu] in done(submenu.flatMap { self?.entries($0) } ?? []) }
            guard let load = submenu.asyncItemsProvider else { return }
            submenu.asyncItemsProvider = nil
            submenu.loading = load { [weak submenu] rows in
                submenu?.items = rows
                let ready = submenu?.loaded
                submenu?.loaded = nil
                ready?()
            }
        }
    }
}

extension LoomMenuPresenter {
    private static func pickId(of entry: LoomMenuEntry) -> Int? {
        guard case let .record(fields) = entry.data else { return nil }
        return fields["pick"]?.asInt
    }

    func bindAndShow(event: PlatformInputEvent, entries: [LoomMenuEntry] = [], window: PlatformWindow?, surface: (any LoomPageView)? = nil, glassAnchor: String? = nil, button: LoomMenuButton? = nil, onShow: (() -> Void)? = nil, onClose: (() -> Void)? = nil, onCleanup: (() -> Void)? = nil, shouldPick: @escaping (Int) -> Bool, onPick: @escaping (Int) -> Void, onHover: ((Int) -> Void)? = nil) -> Bool {
        guard let anchor = morphOwner else { return false }
        self.onShow = { [weak anchor] in (anchor as? LoomPresentationHost)?.setAccessibilitySelected(true); onShow?() }
        self.onClose = { [weak anchor] in
            (anchor as? LoomPresentationHost)?.setAccessibilitySelected(false)
            onClose?()
            if let onCleanup { DispatchQueue.main.async(execute: onCleanup) }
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
        if menuFrame == nil { LoomModalMorphContext.clearOwner(anchor) }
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
