import ColorPalette
import Cocoa
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils
import TelegramTheme
import LoomCore
import LoomUI
import LoomTelegram

public enum LoomAppMenuHooks {
    public static var customPresenter: ((LoomMenuHost, LoomMenuOptions) -> Bool)?
    public static var media: LoomNativeControlFactory?
    public static var hasIcon: (String) -> Bool = { _ in false }
    public static var images: ((NSView) -> LoomImageSource?)?
    public static var context: ((TelegramPresentationTheme) -> LoomUIContext?)?
}

public final class LoomMenuLayerAccessory {
    fileprivate static let prefix = "menulayer:"
    fileprivate let source = prefix + UUID().uuidString
    fileprivate let size: CGSize
    fileprivate let make: () -> LoomHostedLayer
    public init(size: CGSize, make: @escaping () -> LoomHostedLayer) { (self.size, self.make) = (size, make) }
}

final class LoomAppMenuImages: LoomImageSource {
    private var images: [String: CGImage] = [:]
    private var ids: [ObjectIdentifier: String] = [:]
    private let fallback: LoomImageSource?
    private var sources: [LoomImageSource] = []

    init(fallback: LoomImageSource?) { self.fallback = fallback }

    func add(_ source: LoomImageSource) {
        if !sources.contains(where: { $0 === source }) { sources.append(source) }
    }

    func register(_ image: CGImage) -> String {
        let id = ObjectIdentifier(image)
        if let existing = ids[id], images[existing] === image { return existing }
        let name = "menuimg:\(images.count + 1)"
        images[name] = image
        ids[id] = name
        return name
    }

    func handles(_ name: String) -> Bool { images[name] != nil || sources.contains { $0.handles(name) } || fallback?.handles(name) == true }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let image = images[name] { update(image, false); return nil }
        return (sources.first { $0.handles(name) } ?? fallback)?.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? { fallback?.inlineMedia(id, size: size, tint: tint) }
}

public final class LoomAppMenu {
    private static var shown: [LoomAppMenu] = []

    public let menu: LoomMenuHost
    private let appearMode: LoomMenuPresenter.AppearMode
    private var presenter: LoomMenuPresenter?
    private weak var anchor: NSView?
    private var images: LoomAppMenuImages
    private var handlers: [Int: () -> Void] = [:]
    private var hovers: [Int: () -> Void] = [:]
    private var views: [String: LoomViewSlot] = [:]
    private var accessoryLayers: [String: LoomMenuLayerAccessory] = [:]
    private struct NSImageCacheKey: Hashable {
        let image: ObjectIdentifier
        let width: Int
        let height: Int
        let scaleBits: UInt64
    }

    private struct TintedImageCacheKey: Hashable {
        let image: ObjectIdentifier
        let color: UInt32
    }

    private var rowItems: [Int: ContextMenuItem] = [:]
    private var nsImageKeys: [NSImageCacheKey: (image: NSImage, name: String)] = [:]
    private var tintedImageKeys: [TintedImageCacheKey: (image: NSImage, name: String, width: CGFloat)] = [:]
    private var rows: [ObjectIdentifier: (key: String, size: CGSize)] = [:]
    private var counter = 0
    private var waitTimer: Timer?
    private var pendingMenus: [LoomMenuHost] = []
    var testImageIdentity: ((NSImage) -> ObjectIdentifier)?

    public init(menu: LoomMenuHost, appearMode: LoomMenuPresenter.AppearMode = .click) {
        self.menu = menu
        self.appearMode = appearMode
        self.images = LoomAppMenuImages(fallback: nil)
    }

    deinit {
        waitTimer?.invalidate()
    }

    public static var activeWindow: NSWindow? {
        shown.last { $0.presenter?.isClosed == false }?.presenter?.windows.first
    }

    public func show(event: NSEvent, view: NSView) {
        if !menu.items.isEmpty {
            present(event: event, view: view)
            return
        }
        LoomAppMenu.shown.append(self)
        menu.changed = { [weak self, weak view] menu in
            guard let self, let view, !menu.isShown, !menu.items.isEmpty else { return }
            self.stopWaiting()
            self.present(event: event, view: view)
        }
        waitTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.stopWaiting()
            LoomAppMenu.shown.removeAll { $0 === self }
        }
    }

    private func stopWaiting() {
        menu.changed = nil
        waitTimer?.invalidate()
        waitTimer = nil
    }

    private func present(event: NSEvent, view: NSView) {
        let colors = menu.presentation
        let currentTheme = colors == theme.colors ? theme : theme.withUpdatedColors(colors)
        guard let document = LoomMenuDocument.document, let window = event.window ?? view.window,
              let base = LoomAppMenuHooks.context?(currentTheme) ?? InputDataUIHooks.shared.loomEnvironment(currentTheme)?.refreshTheme() else {
            LoomAppMenu.shown.removeAll { $0 === self }
            return
        }
        anchor = view
        images = LoomAppMenuImages(fallback: LoomAppMenuHooks.images?(view))
        let entries = self.entries(menu)
        guard !entries.isEmpty else {
            LoomAppMenu.shown.removeAll { $0 === self }
            return
        }
        let images = self.images
        let media = self.mediaFactory()
        let layers: LoomHostedLayerFactory = { [weak self] element in
            self?.accessoryLayers[element.style.image]?.make()
        }
        let (presenter, _) = LoomMenuDocument.presenter(entries, document: document, context: LoomSkinHost.typography(base), style: LoomMenuDocument.style(menu.presentation), followsTheme: menu.options.presentation == nil, mode: appearMode, maxHeight: 600) { document, context, state in
            let content = LoomView(document: document, context: context, initialState: state, images: images, media: media, layers: layers, trust: .app, rendersInitially: false)
            content.hostedLayerFilter = { $0.style.image.hasPrefix(LoomMenuLayerAccessory.prefix) }
            content.updateNow()
            return content
        }
        presenter.name = menu.name
        presenter.rootSource = menu
        presenter.bottomAnchor = menu.options.bottomAnchor
        presenter.betterInside = menu.options.betterInside
        presenter.sidePanelWindow = menu.options.sideWindow
        presenter.morphOwner = view
        presenter.topPanel = menu.options.topWindow.flatMap(LoomMenuOptions.topPanel)
        presenter.onEvent = { [weak self] name, args in
            guard let self, name == "menuRow", args.count >= 2, let id = args[0].asInt, let item = self.rowItems[id], let event = args[1].asString else { return false }
            return item.rowEvent(event, value: args.count > 2 ? LoomAppMenu.any(args[2]) : nil)
        }
        presenter.onLoadMore = { ($0 as? LoomMenuHost)?.loadMore?() }
        presenter.announceAccessibility = { content in
            DispatchQueue.main.async { [weak content] in if let content { NSAccessibility.post(element: content, notification: .layoutChanged) } }
        }
        let menu = self.menu
        self.presenter = presenter
        LoomAppMenu.shown.removeAll { $0 === self }
        LoomAppMenu.shown.append(self)
        guard presenter.bindAndShow(
            event: event,
            window: window,
            onShow: {
                menu.isShown = true
                menu.options.onShow?()
            },
            onClose: { [weak self] in
                menu.isShown = false
                menu.options.onClose?()
                self?.closeSideWindow()
            },
            onCleanup: { [weak self] in if let self { LoomAppMenu.shown.removeAll { $0 === self } } },
            shouldPick: { [weak self] id in self?.handlers[id] != nil },
            onPick: { [weak self] id in self?.handlers[id]?() },
            onHover: { [weak self] id in self?.hovers[id]?() }
        ), let frame = presenter.menuFrame else {
            LoomAppMenu.shown.removeAll { $0 === self }
            return
        }
        presentSideWindow(menu: frame, parent: window)
    }

    private func presentSideWindow(menu frame: NSRect, parent: NSWindow) {
        guard let side = menu.options.sideWindow, let screen = parent.screen else { return }
        let size = side.frame.size
        let visible = screen.visibleFrame
        var origin = NSPoint(x: frame.maxX - 14, y: frame.maxY - 12 - size.height)
        if origin.x + size.width > visible.maxX { origin.x = frame.minX + 14 - size.width }
        origin.y = max(visible.minY, min(origin.y, visible.maxY - size.height))
        side.setFrame(NSRect(origin: origin, size: size), display: true)
        if let host = presenter?.windows.first { side.order(.below, relativeTo: host.windowNumber) } else { side.makeKeyAndOrderFront(nil) }
        LoomHostMotion.host.play("menuSideShow", [.double(Double(size.width)), .double(Double(size.height)), .bool(origin.x < frame.minX)], [.play("menu.side", on: side.contentView?.layer, flippedParent: side.contentView?.superview?.isFlipped ?? false)])
    }

    private func closeSideWindow() {
        guard let window = menu.options.sideWindow, let view = window.contentView else { return }
        LoomHostMotion.host.play("menuSideHide", [], [.hold("menu.side", on: view.layer, flippedParent: view.superview?.isFlipped ?? false)]) { [weak view, weak window] in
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
            let key = source.hasSuffix(":hot") ? String(source.dropLast(4)) : source
            return self?.views[key]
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
            var visited = Set<ObjectIdentifier>()
            var rebuildRoot = false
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

    private func image(_ image: NSImage, size: NSSize) -> String? {
        let scale = anchor?.window?.backingScaleFactor ?? System.backingScale
        let key = NSImageCacheKey(image: testImageIdentity?(image) ?? ObjectIdentifier(image), width: Int(size.width.rounded()), height: Int(size.height.rounded()), scaleBits: Double(scale).bitPattern)
        if let cached = nsImageKeys[key], cached.image === image { return cached.name }
        var rect = NSRect(origin: .zero, size: size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: scale)]) else { return nil }
        let name = images.register(cg)
        nsImageKeys[key] = (image, name)
        return name
    }

    private func tintedImage(_ image: NSImage, color: NSColor) -> (name: String, width: CGFloat) {
        let key = TintedImageCacheKey(image: testImageIdentity?(image) ?? ObjectIdentifier(image), color: color.argb)
        if let cached = tintedImageKeys[key], cached.image === image { return (cached.name, cached.width) }
        let cg = image.precomposed(color)
        let name = images.register(cg)
        let width = cg.backingSize.width
        tintedImageKeys[key] = (image, name, width)
        return (name, width)
    }

    private func titleValue(_ item: ContextMenuItem, presentation: ColorPalette, color: NSColor) -> (title: String, spans: Value?) {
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
                if returnKey != nil, let event = Platform.current.input.nativeEvent, event.type == .keyDown,
                   event.keyCode == 36 || event.keyCode == 76, !event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
                    let current = LoomMenuNavigation.returnKeyEquivalent(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
                    guard current != nil, current == LoomMenuNavigation.returnKeyEquivalent(key: item.keyEquivalent, modifiers: event.modifierFlags) else { return }
                }
                handler()
            }
        }
        if let hover = item.hover { hovers[id] = hover }
        let extra = item.rowFields
        if !extra.isEmpty {
            rowItems[id] = item
            for (key, value) in extra { fields[key] = self.value(value) }
        }
        var entry = item.entry
        entry.key = key
        entry.hovers = item.hover != nil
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
        case let value as NSColor: return .string(LoomContextMenuRecords.hex(value))
        case let value as NSImage: return .string(image(value, size: value.size) ?? "")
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
            return CFGetTypeID(any as CFTypeRef) == CGImage.typeID ? .string(images.register(any as! CGImage)) : .null
        }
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

    func bindAndShow(event: NSEvent, window: NSWindow?, onShow: (() -> Void)? = nil, onClose: (() -> Void)? = nil, onCleanup: (() -> Void)? = nil, shouldPick: @escaping (Int) -> Bool, onPick: @escaping (Int) -> Void, onHover: ((Int) -> Void)? = nil) -> Bool {
        guard let anchor = morphOwner else { return false }
        self.onShow = { [weak anchor] in
            (anchor as? LoomPresentationHost)?.setAccessibilitySelected(true)
            onShow?()
        }
        self.onClose = { [weak anchor] in
            (anchor as? LoomPresentationHost)?.setAccessibilitySelected(false)
            onClose?()
            if let onCleanup { DispatchQueue.main.async(execute: onCleanup) }
        }
        self.shouldPick = { _, entry in Self.pickId(of: entry).map(shouldPick) ?? false }
        self.onPick = { [weak self] _ in
            guard let picked = self?.pickedRow, let id = Self.pickId(of: picked.entry) else { return }
            if let window = picked.content.window, let image = LoomModalMorph.controlImage(picked.content, rect: picked.rect) {
                LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(picked.content.convert(picked.rect, to: nil)))
            }
            onPick(id)
        }
        if let onHover {
            self.onHover = { _, entry in if let id = Self.pickId(of: entry) { onHover(id) } }
        }
        Platform.current.cursor.set(.arrow)
        routeKeyboardThroughParent(window)
        show(event: event, from: anchor)
        guard menuFrame != nil else {
            LoomModalMorphContext.clearOwner(anchor)
            return false
        }
        return true
    }

    func routeKeyboardThroughParent(_ parent: NSWindow?) {
        guard !blocksParentInput, let window = parent as? Window else { return }
        usesWindowKeyboardRouting = true
        let owner = NSObject()
        let onShow = self.onShow
        self.onShow = { [weak self, weak window] in
            if let window {
                let handle: (NSEvent) -> KeyHandlerResult = { [weak self] event in
                    guard let self, !self.isClosed else { return .rejected }
                    self.handleKeyDown(event)
                    return .invoked
                }
                window.set(handler: handle, with: owner, for: .All, priority: .modal)
                window.set(handler: handle, with: owner, for: .Escape, priority: .supreme)
                window.set(copyHandler: { [weak self] in self?.invokeKeyEquivalent("⌘C") }, with: owner)
            }
            onShow?()
        }
        let onClose = self.onClose
        self.onClose = { [weak window] in
            window?.removeAllHandlers(for: owner)
            onClose?()
        }
    }
}
