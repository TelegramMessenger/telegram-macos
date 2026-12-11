import Cocoa
import LoomNative
import TGUIKit
import TelegramTheme
import LoomCore
import LoomUI
import LoomTelegram

public enum LoomAppMenuHooks {
    public static var media: LoomNativeControlFactory?
    public static var lottie: (ContextMenuItem, NSColor) -> String? = { _, _ in nil }
    public static var hasIcon: (String) -> Bool = { _ in false }
    public static var emoji: (Any) -> String? = { _ in nil }
    public static var images: ((NSView) -> LoomImageSource?)?
    public static var context: ((TelegramPresentationTheme) -> LoomUIContext?)?
    public static var menuAnimationIcon: (String) -> ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)? = { _ in nil }
}

final class LoomAppMenuImages: LoomImageSource {
    private var images: [String: CGImage] = [:]
    private let fallback: LoomImageSource?
    private var counter = 0

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func register(_ image: CGImage) -> String {
        counter += 1
        let name = "menuimg:\(counter)"
        images[name] = image
        return name
    }

    func handles(_ name: String) -> Bool {
        images[name] != nil || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let image = images[name] {
            update(image, false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

private final class LoomAppMenuHostedControl: LoomNativeControl {
    let view: NSView
    private let apply: (Element) -> Void

    init(view: NSView, apply: @escaping (Element) -> Void) {
        self.view = view
        self.apply = apply
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        apply(element)
    }
}

private final class LoomAppMenuDrawableHost: NSView {
    let drawable: AppMenuItemImageDrawable
    private var hot = false

    init(_ drawable: AppMenuItemImageDrawable) {
        self.drawable = drawable
        super.init(frame: NSRect(origin: .zero, size: drawable.frame.size))
        drawable.setFrameOrigin(.zero)
        addSubview(drawable)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(hot: Bool) {
        guard hot != self.hot else { return }
        self.hot = hot
        drawable.updateState(hot ? .Hover : .Normal)
    }
}

private final class LoomAppMenuViewHost: NSView {
    let content: NSView

    init(_ content: NSView) {
        self.content = content
        super.init(frame: NSRect(origin: .zero, size: content.frame.size))
        content.setFrameOrigin(.zero)
        addSubview(content)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class LoomAppMenuRowViewHost: NSView {
    let content: NSView
    private let row: ContextMenuRowView
    private var hot = false

    init(_ row: ContextMenuRowView) {
        self.row = row
        self.content = row.make()
        super.init(frame: NSRect(origin: .zero, size: row.size))
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        row.interactive ? super.hitTest(point) : nil
    }

    func update(hot: Bool) {
        guard hot != self.hot else { return }
        self.hot = hot
        row.update?(content, hot)
    }
}

public final class LoomAppMenu {
    private static var shown: [LoomAppMenu] = []

    public let menu: ContextMenu
    private let appearMode: AppMenu.AppearMode
    private var presenter: LoomMenuPresenter?
    private weak var anchor: NSView?
    private var images: LoomAppMenuImages
    private var handlers: [Int: () -> Void] = [:]
    private var hovers: [Int: () -> Void] = [:]
    private var views: [String: () -> NSView] = [:]
    private var rowItems: [Int: ContextMenuItem] = [:]
    private var rowViewKeys: [ObjectIdentifier: String] = [:]
    private var rowViewHosts: [String: LoomAppMenuRowViewHost] = [:]
    private var counter = 0
    private var observations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    private var itemObservations: [NSKeyValueObservation] = []
    private var observedItems: Set<ObjectIdentifier> = []
    private var waiting: NSKeyValueObservation?
    private var waitTimer: Timer?
    private var pendingRefresh: Set<ObjectIdentifier> = []
    private var pendingMenus: [ContextMenu] = []
    private var context: LoomUIContext?

    public init(menu: ContextMenu, appearMode: AppMenu.AppearMode = .click) {
        self.menu = menu
        self.appearMode = appearMode
        self.images = LoomAppMenuImages(fallback: nil)
    }

    deinit {
        waiting?.invalidate()
        waitTimer?.invalidate()
        observations.values.forEach { $0.invalidate() }
        itemObservations.forEach { $0.invalidate() }
    }

    public static func install() {
        AppMenu.presenter = (
            activeMenu: { LoomAppMenu.activeMenu() },
            present: { menu, event, view, mode in LoomAppMenu(menu: menu, appearMode: mode).show(event: event, view: view) },
            closeAll: { LoomMenuPresenter.closeAll() },
            keepOpen: { LoomMenuPresenter.keepOpenOnNextMouseUp() }
        )
    }

    static func activeMenu() -> (window: NSWindow, name: String?)? {
        shown.removeAll { $0.presenter?.isClosed != false }
        guard let menu = shown.last, let window = menu.presenter?.windows.first else { return nil }
        return (window, menu.menu.name)
    }

    public func show(event: NSEvent, view: NSView) {
        if !menu.contextItems.isEmpty {
            present(event: event, view: view)
            return
        }
        LoomAppMenu.shown.append(self)
        waiting = menu.observe(\._items, options: [.new]) { [weak self, weak view] menu, _ in
            guard let self, let view, !menu.isShown, !menu.contextItems.isEmpty else { return }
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
        waiting?.invalidate()
        waiting = nil
        waitTimer?.invalidate()
        waitTimer = nil
    }

    private func present(event: NSEvent, view: NSView) {
        guard let document = LoomMenuDocument.document, let window = event.window ?? view.window else { return }
        let colors = menu.presentation.colors
        let currentTheme = colors == theme.colors ? theme : theme.withUpdatedColors(colors)
        guard let context = LoomAppMenuHooks.context?(currentTheme) ?? InputDataUIHooks.shared.loomEnvironment(currentTheme)?.context else { return }
        self.context = context
        anchor = view
        images = LoomAppMenuImages(fallback: LoomAppMenuHooks.images?(view))
        let entries = self.entries(menu)
        guard !entries.isEmpty else { return }
        let images = self.images
        let media = self.mediaFactory()
        let presenter = LoomMenuPresenter(entries: entries, style: LoomMenuDocument.style(menu.presentation), appearMode: appearMode == .hover ? .hover : .click, maxHeight: menu.maxHeight) { items in
            LoomView(document: document, context: context, initialState: ["items": items], images: images, media: media, trust: .app)
        }
        presenter.name = menu.name
        presenter.rootSource = menu
        presenter.bottomAnchor = menu.bottomAnchor
        presenter.betterInside = menu.betterInside
        presenter.sidePanelWindow = menu.sideWindow
        presenter.morphOwner = view
        if let top = menu.topWindow {
            presenter.topPanel = LoomMenuOptions.topPanel(top)
        }
        let menu = self.menu
        presenter.onShow = { [weak view] in
            menu.isShown = true
            menu.onShow(menu)
            (view as? Control)?.isSelected = true
        }
        presenter.onClose = { [weak self, weak view] in
            menu.isShown = false
            menu.onClose()
            (view as? Control)?.isSelected = false
            self?.closeSideWindow()
            DispatchQueue.main.async {
                if let view { ModalMorphContextSource.clearOwner(view) }
                if let self { LoomAppMenu.shown.removeAll { $0 === self } }
            }
        }
        presenter.shouldPick = { [weak self] _, entry in
            guard let self, case let .record(fields) = entry.data, let id = fields["pick"]?.asInt else { return false }
            return self.handlers[id] != nil
        }
        presenter.onPick = { [weak self, weak presenter] _ in
            guard let self, let picked = presenter?.pickedRow, case let .record(fields) = picked.entry.data, let id = fields["pick"]?.asInt, let handler = self.handlers[id] else { return }
            if let window = picked.content.window, let image = ModalMorphTransition.controlImage(picked.content, rect: picked.rect) {
                ModalMorphContextSource.register(image: image, screenRect: window.convertToScreen(picked.content.convert(picked.rect, to: nil)))
            }
            handler()
        }
        presenter.onHover = { [weak self] _, entry in
            guard let self, case let .record(fields) = entry.data, let id = fields["pick"]?.asInt else { return }
            self.hovers[id]?()
        }
        presenter.onEvent = { [weak self] name, args in
            guard let self, name == "menuRow", args.count >= 2, let id = args[0].asInt, let item = self.rowItems[id], let event = args[1].asString else { return false }
            return item.rowEvent(event, value: args.count > 2 ? LoomAppMenu.any(args[2]) : nil)
        }
        presenter.onLoadMore = { source in
            (source as? ContextMenu)?.loadMore?()
        }
        presenter.announceAccessibility = { content in
            DispatchQueue.main.async { [weak content] in
                guard let content else { return }
                NSAccessibility.post(element: content, notification: .layoutChanged)
            }
        }
        self.presenter = presenter
        LoomAppMenu.shown.removeAll { $0 === self }
        LoomAppMenu.shown.append(self)
        NSCursor.arrow.set()
        ModalMorphContextSource.registerOwner(view)
        presenter.routeKeyboardThroughParent(window)
        presenter.show(event: event, from: view)
        guard let frame = presenter.menuFrame else {
            LoomAppMenu.shown.removeAll { $0 === self }
            ModalMorphContextSource.clearOwner(view)
            return
        }
        presentSideWindow(menu: frame, parent: window)
    }

    private static let sideOverlap: CGFloat = 14
    private static let sideTopInset: CGFloat = 12

    private func presentSideWindow(menu frame: NSRect, parent: NSWindow) {
        guard let side = menu.sideWindow, let screen = parent.screen else { return }
        let size = side.frame.size
        let visible = screen.visibleFrame
        let rect = frame
        var origin = NSPoint(x: rect.maxX - LoomAppMenu.sideOverlap, y: rect.maxY - LoomAppMenu.sideTopInset - size.height)
        if origin.x + size.width > visible.maxX {
            origin.x = rect.minX + LoomAppMenu.sideOverlap - size.width
        }
        origin.y = max(visible.minY, min(origin.y, visible.maxY - size.height))
        side.setFrame(NSRect(origin: origin, size: size), display: true)
        if let host = presenter?.windows.first {
            side.order(.below, relativeTo: host.windowNumber)
        } else {
            side.makeKeyAndOrderFront(nil)
        }
        let leading = origin.x < rect.minX
        side.contentView?.layer?.animateAlpha(from: 0.1, to: 1, duration: 0.2)
        side.contentView?.layer?.animateScaleSpringFrom(anchor: NSPoint(x: leading ? size.width : 0, y: size.height), from: 0.3, to: 1, duration: 0.28, bounce: true)
    }

    private func closeSideWindow() {
        guard let window = menu.sideWindow, let view = window.contentView else { return }
        view.layer?.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak view, weak window] completed in
            if completed {
                view?.removeFromSuperview()
            }
            window?.orderOut(nil)
        })
    }

    private func nextId() -> Int {
        counter += 1
        return counter
    }

    private func mediaFactory() -> LoomNativeControlFactory {
        let fallback = LoomAppMenuHooks.media
        return { [weak self] element, changed in
            let source = element.style.image
            if source.hasPrefix("menuview:") {
                let key = source.hasSuffix(":hot") ? String(source.dropLast(4)) : source
                guard let make = self?.views[key] else { return nil }
                let view = make()
                return LoomAppMenuHostedControl(view: view, apply: { element in
                    let hot = element.style.image.hasSuffix(":hot")
                    (view as? LoomAppMenuDrawableHost)?.update(hot: hot)
                    (view as? LoomAppMenuRowViewHost)?.update(hot: hot)
                })
            }
            return fallback?(element, changed)
        }
    }

    private func observe(_ menu: ContextMenu) {
        let key = ObjectIdentifier(menu)
        guard observations[key] == nil else { return }
        observations[key] = menu.observe(\._items, options: [.new]) { [weak self] menu, _ in
            self?.scheduleRefresh(menu)
        }
    }

    private func scheduleRefresh(_ menu: ContextMenu) {
        let key = ObjectIdentifier(menu)
        guard !pendingRefresh.contains(key) else { return }
        let first = pendingRefresh.isEmpty
        pendingRefresh.insert(key)
        pendingMenus.append(menu)
        guard first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self else { return }
            let menus = self.pendingMenus
            self.pendingMenus = []
            self.pendingRefresh = []
            guard let presenter = self.presenter, !presenter.isClosed else { return }
            var visited = Set<ObjectIdentifier>()
            var rebuildRoot = false
            for menu in menus where visited.insert(ObjectIdentifier(menu)).inserted {
                let entries = self.entries(menu)
                presenter.update(source: menu, entries: entries)
                if menu !== self.menu, !presenter.updateSubmenu(source: menu, entries: entries) {
                    var current = menu.supermenu
                    while let level = current as? ContextMenu, visited.insert(ObjectIdentifier(level)).inserted {
                        presenter.update(source: level, entries: self.entries(level))
                        current = level.supermenu
                    }
                    rebuildRoot = true
                }
            }
            if rebuildRoot, visited.insert(ObjectIdentifier(self.menu)).inserted {
                presenter.update(source: self.menu, entries: self.entries(self.menu))
            }
        }
    }

    private static func purify(_ items: [ContextMenuItem]) -> [ContextMenuItem] {
        var result: [ContextMenuItem] = []
        for item in items {
            if item is ContextSeparatorItem, result.isEmpty || result.last is ContextSeparatorItem { continue }
            result.append(item)
        }
        if result.last is ContextSeparatorItem { result.removeLast() }
        return result
    }

    private func entries(_ menu: ContextMenu) -> [LoomMenuEntry] {
        observe(menu)
        let items = menu.contextItems
        items.forEach(observeItem)
        return LoomAppMenu.purify(items.filter { !$0.isHidden }).compactMap { entry($0, in: menu) }
    }

    private func image(_ image: NSImage, size: NSSize) -> String? {
        let scale = anchor?.window?.backingScaleFactor ?? System.backingScale
        var rect = NSRect(origin: .zero, size: size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: scale)]) else { return nil }
        return images.register(cg)
    }

    private func image(_ cg: CGImage) -> String {
        images.register(cg)
    }

    private func entry(_ item: ContextMenuItem, in menu: ContextMenu) -> LoomMenuEntry? {
        guard !item.isHidden else { return nil }
        if item is ContextSeparatorItem {
            return LoomMenuEntry(title: "", separator: true, data: .record(["separator": .bool(true)]))
        }
        return plainEntry(item, presentation: menu.presentation)
    }

    private func titleValue(_ item: ContextMenuItem, presentation: AppMenu.Presentation) -> (title: String, spans: Value?) {
        let color = presentation.primaryColor(item)
        if let attributed = item.attributedTitle ?? item.richTitle {
            return (attributed.string, LoomContextMenuRecords.spans(attributed, emoji: LoomAppMenuHooks.emoji))
        }
        let title = item.title
        guard title.contains("**") || title.contains("](") || title.contains("__") else { return (title, nil) }
        let parsed = parseMarkdownIntoAttributedString(title, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: color), bold: MarkdownAttributeSet(font: .bold(.text), textColor: color), link: MarkdownAttributeSet(font: .bold(.text), textColor: presentation.colors.accentIcon), linkAttribute: { contents in
            return (NSAttributedString.Key.link.rawValue, contents)
        }))
        return (parsed.string, LoomContextMenuRecords.spans(parsed, emoji: LoomAppMenuHooks.emoji))
    }

    private func plainEntry(_ item: ContextMenuItem, presentation: AppMenu.Presentation) -> LoomMenuEntry {
        let color = presentation.primaryColor(item)
        let (title, spans) = titleValue(item, presentation: presentation)
        var fields: [String: Value] = [
            "title": .string(title),
            "full": .bool(true),
            "destructive": .bool(item.itemMode == .destruct),
            "checked": .bool(item.state == .on),
        ]
        if let spans { fields["spans"] = spans }
        if !item.isEnabled { fields["enabled"] = .bool(false) }
        let returnKey = LoomMenuNavigation.returnKeyEquivalent(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
        let key = returnKey ?? item.keyEquivalentValue.rawValue
        if !key.isEmpty { fields["key"] = .string(key) }
        if !item.removeTail { fields["wrap"] = .int(Int(item.overrideWidth ?? 300)) }
        if let make = item.itemImage {
            if let name = LoomAppMenuHooks.lottie(item, color), LoomAppMenuHooks.hasIcon(name) {
                fields["lottie"] = .string(name)
            } else {
                var first: AppMenuItemImageDrawable? = make(color, item)
                let drawable = first!
                let key = "menuview:\(nextId())"
                views[key] = {
                    defer { first = nil }
                    return LoomAppMenuDrawableHost(first ?? make(color, item))
                }
                fields["drawable"] = .record(["source": .string(key), "width": .double(Double(drawable.frame.width)), "height": .double(Double(drawable.frame.height))])
            }
        } else if let image = item.image, let name = self.image(image, size: NSSize(width: 18, height: 18)) {
            fields["image"] = .string(name)
        }
        if let custom = item.customTextView?() {
            let key = "menuview:\(nextId())"
            let size = custom.frame.size
            var made = false
            views[key] = {
                if !made, let view = item.customTextView?() ?? nil {
                    made = true
                    return LoomAppMenuViewHost(view)
                }
                return LoomAppMenuViewHost(item.customTextView?() ?? NSView(frame: NSRect(origin: .zero, size: size)))
            }
            fields["custom"] = .record(["source": .string(key), "width": .double(Double(size.width)), "height": .double(Double(size.height))])
        }
        if item.state == .on, let stateOn = item.stateOnImage {
            fields["checkImage"] = .string(image(stateOn.precomposed(color)))
        }
        if item.locked {
            if let lock = item.lockImage, let name = image(lock, size: lock.size) {
                fields["lock"] = .string(name)
                fields["lockWidth"] = .double(Double(lock.size.width))
            } else if let lock = NSImage(named: "Icon_EmojiLock") {
                let cg = lock.precomposed(item.isEnabled ? presentation.textColor : presentation.disabledTextColor)
                fields["lock"] = .string(image(cg))
                fields["lockWidth"] = .double(Double(cg.backingSize.width))
            }
        }
        let id = nextId()
        fields["pick"] = .int(id)
        if let handler = item.handler {
            handlers[id] = { [item] in
                guard item.isEnabled, !item.isHidden else { return }
                if returnKey != nil, let event = NSApp.currentEvent, event.type == .keyDown,
                   event.keyCode == 36 || event.keyCode == 76, !event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
                    let current = LoomMenuNavigation.returnKeyEquivalent(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
                    let requested = LoomMenuNavigation.returnKeyEquivalent(key: item.keyEquivalent, modifiers: event.modifierFlags)
                    guard current != nil, current == requested else { return }
                }
                handler()
            }
        }
        if let hover = item.hover {
            hovers[id] = hover
        }
        let extra = item.rowFields
        if !extra.isEmpty {
            rowItems[id] = item
            for (key, value) in extra {
                fields[key] = self.value(value)
            }
        }
        observeItem(item)
        var entry = LoomMenuEntry(title: item.title, enabled: item.isEnabled, key: key, data: .null, hovers: item.hover != nil)
        attachSubmenu(item, to: &entry, fields: &fields)
        if entry.hasSubmenu {
            entry.picksWithSubmenu = handlers[id] != nil
        }
        if fields["inert"] == .bool(true) { entry.inert = true }
        entry.data = .record(LoomRecord(fields))
        return entry
    }

    private func value(_ any: Any) -> Value {
        switch any {
        case let value as Value:
            return value
        case let value as String:
            return .string(value)
        case let value as Bool:
            return .bool(value)
        case let value as Int:
            return .int(value)
        case let value as Int32:
            return .int(Int(value))
        case let value as Double:
            return .double(value)
        case let value as CGFloat:
            return .double(Double(value))
        case let value as NSColor:
            return .string(LoomContextMenuRecords.hex(value))
        case let value as NSImage:
            return .string(image(value, size: value.size) ?? "")
        case let value as ContextMenuRowView:
            let id = ObjectIdentifier(value)
            let key: String
            if let current = rowViewKeys[id] {
                key = current
            } else {
                key = "menuview:\(nextId())"
                rowViewKeys[id] = key
                views[key] = { [weak self] in
                    if let host = self?.rowViewHosts[key] { return host }
                    let host = LoomAppMenuRowViewHost(value)
                    self?.rowViewHosts[key] = host
                    return host
                }
            }
            return .record(["source": .string(key), "width": .double(Double(value.size.width)), "height": .double(Double(value.size.height))])
        case let value as [Any]:
            return .list(value.map { self.value($0) })
        case let value as [String: Any]:
            var fields = value.mapValues { self.value($0) }
            if let view = value["view"] as? ContextMenuRowView, case let .record(record) = self.value(view) {
                fields["view"] = nil
                for key in ["source", "width", "height"] {
                    fields[key] = record[key]
                }
            }
            return .record(LoomRecord(fields))
        default:
            if CFGetTypeID(any as CFTypeRef) == CGImage.typeID {
                return .string(image(any as! CGImage))
            }
            return .null
        }
    }

    static func any(_ value: Value) -> Any? {
        switch value {
        case .null: return nil
        case let .bool(v): return v
        case let .int(v): return v
        case let .double(v): return v
        case let .string(v): return v
        case let .list(v): return v.map { any($0) as Any }
        default: return nil
        }
    }

    private func observeItem(_ item: ContextMenuItem) {
        let refresh: () -> Void = { [weak self, weak item] in
            guard let self, let menu = item?.menu as? ContextMenu else { return }
            self.scheduleRefresh(menu)
        }
        item.redraw = refresh
        guard observedItems.insert(ObjectIdentifier(item)).inserted else { return }
        itemObservations.append(item.observe(\.title, options: [.new]) { _, _ in refresh() })
        itemObservations.append(item.observe(\.image, options: [.new]) { _, _ in refresh() })
        itemObservations.append(item.observe(\.isEnabled, options: [.new]) { _, _ in refresh() })
        itemObservations.append(item.observe(\.isHidden, options: [.new]) { _, _ in refresh() })
        itemObservations.append(item.observe(\.keyEquivalent, options: [.new]) { _, _ in refresh() })
        itemObservations.append(item.observe(\.keyEquivalentModifierMask, options: [.new]) { _, _ in refresh() })
    }

    private func attachSubmenu(_ item: ContextMenuItem, to entry: inout LoomMenuEntry, fields: inout [String: Value]) {
        guard let submenu = item.submenu as? ContextMenu else { return }
        fields["more"] = .bool(true)
        entry.source = submenu
        if !submenu.contextItems.isEmpty {
            entry.submenu = entries(submenu)
            if entry.submenu.isEmpty { entry.loadSubmenu = { $0([]) } }
            return
        }
        entry.loadSubmenu = { [weak self, weak submenu] done in
            guard let self, let submenu else { return done([]) }
            submenu.loadAsyncItems()
            if submenu.isLoadingAsyncItems {
                submenu.asyncItemsLoaded = { [weak self, weak submenu] in
                    guard let self, let submenu else { return done([]) }
                    done(self.entries(submenu))
                }
            } else {
                done(self.entries(submenu))
            }
        }
    }
}

extension LoomMenuPresenter {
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
