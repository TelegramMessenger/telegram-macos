import ColorPalette
import Cocoa
import LoomAppKit; import Colors; import ColorEquality
import TelegramTheme
import LoomCore
import LoomUI
import LoomTelegram

public protocol LoomMenuSizingAccessory: AnyObject { func panelWidth(for menuWidth: @autoclosure () -> CGFloat) -> CGFloat? }
private weak var shownLoomMenu: LoomMenuHost?
private var shownMenuPresenters: [LoomMenuPresenter] = []

final class LoomDocumentMenuLevel {
    let id: Value
    init(id: Value) { self.id = id }
}

final class LoomDocumentMenuSession {
    weak var view: LoomView?
    weak var presenter: LoomMenuPresenter?
    var leaves: [LoomMenuItem]
    let sliderLine: String
    private var scrubbing: Set<Int> = []
    private var levels: [Value: LoomDocumentMenuLevel] = [:]

    init(view: LoomView?, leaves: [LoomMenuItem], sliderLine: String) { (self.view, self.leaves, self.sliderLine) = (view, leaves, sliderLine) }

    func level(_ id: Value) -> LoomDocumentMenuLevel {
        if let level = levels[id] { return level }
        let level = LoomDocumentMenuLevel(id: id)
        levels[id] = level
        return level
    }

    func levelId(_ source: AnyObject?) -> Value { (source as? LoomDocumentMenuLevel)?.id ?? .null }

    func update(_ entries: [LoomMenuEntry], in presenter: LoomMenuPresenter) {
        presenter.update(source: self, entries: entries)
        func walk(_ list: [LoomMenuEntry]) {
            for entry in list where !entry.submenu.isEmpty {
                if let source = entry.source { presenter.update(source: source, entries: entry.submenu) }
                walk(entry.submenu)
            }
        }
        walk(entries)
    }

    func rowEvent(_ args: [Value], pick: (LoomMenuItem) -> Void, slide: ((LoomMenuItem, Double, Bool) -> Void)?) -> Bool {
        guard args.count >= 2 else { return false }
        let index = args[0].asInt.flatMap { leaves.indices.contains($0) && leaves[$0].slider != nil ? $0 : nil }
        switch args[1].asString {
        case "strip":
            guard args.count >= 3, args[2] != .null else { return false }
            pick(LoomMenuItem(title: "", reply: args[2]))
            return true
        case "sliderStart":
            if let index { scrubbing.insert(index) }
        case "sliderEnd":
            if let index, let slider = leaves[index].slider { scrubbing.remove(index); slide?(leaves[index], slider.value, true) }
        case "slider":
            if let index, let slider = leaves[index].slider, args.count >= 3, let value = args[2].asDouble, value.isFinite {
                let moved = LoomMenuSlider(min: slider.min, max: slider.max, value: value, mid: slider.mid, icon: slider.icon, iconOff: slider.iconOff, line: slider.line)
                leaves[index].slider = moved
                slide?(leaves[index], moved.value, !scrubbing.contains(index))
            }
        default: break
        }
        return false
    }
}

private var shownMenuSession: LoomDocumentMenuSession?

public struct LoomMenuOptions {
    public var event: NSEvent?
    public var topPanel: LoomMenuPresenter.TopPanel?
    public var bottomAnchor: Bool
    public var blocksParentInput = false
    public var allowsNestedPresentation = false
    public weak var anchor: NSView?
    public var betterInside: Bool
    public var onShow: (() -> Void)?
    public var onClose: (() -> Void)?
    public var announceAccessibility: ((LoomView) -> Void)?
    public var context: LoomUIContext?
    public var style: LoomMenuPresenter.Style?
    public var presentation: ColorPalette?
    public var images: LoomImageSource?
    public var layers: LoomHostedLayerFactory?

    public init(event: NSEvent? = nil, topPanel: LoomMenuPresenter.TopPanel? = nil, bottomAnchor: Bool = false, anchor: NSView? = nil, betterInside: Bool = false) {
        self.event = event
        self.topPanel = topPanel
        self.bottomAnchor = bottomAnchor
        self.anchor = anchor
        self.betterInside = betterInside
    }

    public init(_ menu: LoomMenuHost, event: NSEvent?, anchor: NSView? = nil) {
        self.init(event: event, topPanel: menu.options.topWindow.flatMap(LoomMenuOptions.topPanel), bottomAnchor: menu.options.bottomAnchor, anchor: anchor, betterInside: menu.options.betterInside)
        self.onShow = { menu.options.onShow?() }
        self.onClose = { menu.options.onClose?() }
    }

    private static var cursorAppearanceKey = 0

    private typealias Accessory = (owner: AnyObject, appear: () -> ((NSPoint) -> Void)?)

    public static func setCursorAppearance(_ owner: AnyObject, for view: NSView, appear: @escaping () -> ((NSPoint) -> Void)?) {
        objc_setAssociatedObject(view, &cursorAppearanceKey, (owner, appear), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    public static func cursorAppearance(for view: NSView) -> AnyObject? {
        (objc_getAssociatedObject(view, &cursorAppearanceKey) as? Accessory)?.owner
    }

    public static func topPanel(_ window: Window) -> LoomMenuPresenter.TopPanel? {
        guard let view = window.contentView?.subviews.first else { return nil }
        let accessory = objc_getAssociatedObject(view, &cursorAppearanceKey) as? Accessory
        let cursor = accessory?.appear()
        var panel = LoomMenuPresenter.TopPanel(view: view, size: window.frame.size, extra: cursor == nil ? 0 : LoomMenuPresenter.topPanelOverlap, appear: cursor)
        panel.alignsToOuterFrame = accessory != nil
        return panel
    }
}

private struct PendingMenu {
    weak var view: LoomView?
    let options: LoomMenuOptions
}

private var pendingMenu: PendingMenu?

public final class LoomContextMenuRecords {
    private var handlers: [() -> Void] = []
    private var hovers: [Int: () -> Void] = [:]
    private let custom: ((ContextMenuItem) -> [String: Value]?)?
    public private(set) var rejection: String?

    public init(custom: ((ContextMenuItem) -> [String: Value]?)? = nil) { self.custom = custom }
    public static func hex(_ color: NSColor) -> String { LoomColorHex.clampedSRGB(color.srgba) }

    public func records(_ items: [ContextMenuItem]) -> Value? {
        var handlers: [() -> Void] = []
        var hovers: [Int: () -> Void] = [:]
        var rejection: String?
        func reject(_ item: ContextMenuItem, _ reason: String) -> [Value]? { rejection = "\(item.title): \(reason)"; return nil }
        func register(_ item: ContextMenuItem) -> Int {
            let id = handlers.count
            handlers.append { [handler = item.handler] in if item.isEnabled && !item.isHidden { handler?() } }
            return id
        }
        func convert(_ items: [ContextMenuItem]) -> [Value]? {
            var out: [Value] = []
            for item in items where !item.isHidden {
                if item.isSeparatorItem { out.append(.record(["separator": .bool(true)])); continue }
                if type(of: item) != ContextMenuItem.self {
                    guard var record = custom?(item) else { return reject(item, "\(type(of: item))") }
                    record["id"] = .int(register(item))
                    out.append(.record(LoomRecord(record)))
                    continue
                }
                if item.locked { return reject(item, "locked") }
                if item.image != nil { return reject(item, "image") }
                if item.stateOnImage != nil { return reject(item, "stateOnImage") }
                if item.customImage != nil { return reject(item, "customImage") }
                if !item.removeTail, item.overrideWidth == nil { return reject(item, "removeTail without overrideWidth") }
                var record: [String: Value] = ["title": .string(item.titleSpans.map(LoomSpans.plainText) ?? item.title), "destructive": .bool(item.destructive), "checked": .bool(item.state == .on)]
                if let name = item.itemImage { record["icon"] = .string(name) }
                if let spans = item.titleSpans { record["spans"] = spans }
                if !item.isEnabled { record["enabled"] = .bool(false) }
                let key = LoomMenuNavigation.returnKeyEquivalent(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask) ?? item.keyEquivalentValue.rawValue
                if !key.isEmpty { record["key"] = .string(key) }
                if !item.removeTail, let width = item.overrideWidth { record["wrap"] = .int(Int(width)) }
                if let submenu = item.documentSubmenu {
                    guard let children = convert(submenu.items) else { return nil }
                    record["items"] = .list(children)
                }
                if item.documentSubmenu == nil || item.handler != nil {
                    let id = register(item)
                    record["id"] = .int(id)
                    if item.documentSubmenu == nil, let hover = item.hover { record["hover"] = .bool(true); hovers[id] = hover }
                }
                out.append(.record(record))
            }
            return out
        }
        let list = convert(items)
        self.rejection = rejection
        guard let list else { return nil }
        (self.handlers, self.hovers) = (handlers, hovers)
        return .list(list)
    }

    public func pick(_ id: Value) {
        guard let index = id.asInt, handlers.indices.contains(index) else { return }
        let handler = handlers[index]
        (handlers, hovers) = ([], [:])
        handler()
    }

    @discardableResult
    public func hover(_ id: Value) -> Bool {
        guard let index = id.asInt, let hover = hovers[index] else { return false }
        hover()
        return true
    }
}

public enum LoomMenuDocument {
    #if DEBUG
    fileprivate static let source = LoomScreenSource.bundled(id: "ui.menu", bundle: .module)
    private static var bundled: Document? { try? source.developmentDocument() }
    #else
    private static let bundled = try? LoomScreenSource.bundled(id: "ui.menu", bundle: .module).bundledDocument()
    #endif
    public static var document: Document? {
        guard let resolver = LoomSkinHost.menuResolver, resolver.overrideURL(id: "ui.menu") == nil else { return bundled }
        return bundled.map { resolver.resolve(id: "ui.menu", bundled: $0).0 }
    }
    static func styled(_ context: LoomUIContext) -> LoomUIContext { LoomSkinHost.menuResolver == nil ? context : LoomSkinHost.style?("ui.menu", context, .bundled) ?? context }

    static func presenter(_ entries: [LoomMenuEntry], document: Document, context base: LoomUIContext, style: LoomMenuPresenter.Style, followsTheme: Bool, mode: LoomMenuPresenter.AppearMode = .click, maxHeight: CGFloat? = nil, make: @escaping (Document, LoomUIContext, [String: Value]) -> LoomView) -> (LoomMenuPresenter, () -> CGFloat) {
        var context = styled(base)
        var skin = skinState(dark: style.dark)
        var panel = style
        let levels = NSHashTable<LoomView>.weakObjects()
        if followsTheme {
            context.theme.colors["menuBackground"] = style.fill
            panel.fill = NSColor.clear.cgColor
        }
        var current = document
        let rows = skinned(entries)
        var prepared: LoomView?
        func makeView(_ items: Value) -> LoomView { make(current, context, ["items": items, "skin": skin]) }
        func measuredWidth() -> CGFloat {
            let menu = prepared ?? makeView(.list(rows.map { $0.data }))
            prepared = menu
            return max(LoomMenuLayout.minWidth, LoomMenuLayout.naturalSize(menu).width)
        }
        let presenter = LoomMenuPresenter(entries: rows, style: panel, appearMode: mode, maxHeight: maxHeight) { items in
            defer { prepared = nil }
            return prepared ?? makeView(items)
        }
        if followsTheme {
            let binding = LoomChromeTheme { theme in
                guard let base = InputDataUIHooks.current?.loomEnvironment(theme)?.refreshTheme() ?? LoomAppMenuHooks.context?(theme) else { return }
                context = styled(LoomSkinHost.typography(base))
                context.theme.colors["menuBackground"] = Self.style().fill
                skin = skinState(dark: theme.colors.isDark)
                for view in levels.allObjects {
                    view.runtime.set("skin", skin)
                    view.update(theme: context)
                    view.window?.appearance = theme.appearance
                }
            }
            presenter.onLevel = { [binding] view, _ in
                withExtendedLifetime(binding) { levels.add(view) }
                view.backgroundToken = "menuBackground"
            }
        }
        #if DEBUG
        presenter.liveDocument = source.observeDevelopment { [weak presenter] _ in
            guard let document = Self.document, current != document else { return }
            current = document
            presenter?.reloadDocument(document, context: context)
        }
        #endif
        return (presenter, measuredWidth)
    }

    public static func sliderLine(_ presentation: ColorPalette = theme.colors) -> String {
        LoomContextMenuRecords.hex(presentation.grayIcon.withAlphaComponent(0.14).darker(amount: 0.4))
    }

    public static func entries(_ items: [LoomMenuItem], hasIcon: (String) -> Bool, sliderLine: String = sliderLine(), level: @escaping (Value) -> AnyObject? = { _ in nil }) -> (entries: [LoomMenuEntry], leaves: [LoomMenuItem]) {
        var leaves: [LoomMenuItem] = []
        func entry(_ item: LoomMenuItem) -> LoomMenuEntry {
            let submenu = item.submenu.map(entry)
            let picksWithSubmenu = item.picksWithSubmenu && !submenu.isEmpty
            let label = item.display["follow"] != nil
            let pick = item.separator || label || (!submenu.isEmpty && !picksWithSubmenu) ? -1 : leaves.count
            if pick >= 0 { leaves.append(item) }
            let icon = item.icon.flatMap { hasIcon($0) ? $0 : nil } ?? ""
            var fields: [String: Value] = ["title": .string(item.title), "lottie": .string(icon), "checked": .bool(item.checked), "destructive": .bool(item.destructive), "separator": .bool(item.separator), "items": .list(submenu.map { $0.data }), "pick": .int(pick)]
            if item.spans != .null { fields["spans"] = item.spans }
            if !item.enabled { fields["enabled"] = .bool(false) }
            if !item.key.isEmpty { fields["key"] = .string(item.key) }
            if item.wrap > 0 { fields["wrap"] = .int(item.wrap) }
            if !item.image.isEmpty { fields["image"] = .string(item.image) }
            if item.iconSpace { fields["iconSpace"] = .bool(true) }
            if item.nameMark != .null { fields["nameMark"] = item.nameMark }
            if item.badgeSpace { (fields["badge"], fields["badgeSpace"]) = (.string(item.badge), .bool(true)) }
            if !item.avatar.isEmpty { (fields["avatar"], fields["status"], fields["ring"], fields["lock"]) = (.string(item.avatar), .string(item.status), .bool(item.ring), .bool(item.lock)) }
            let header = item.display["header"]?.isTruthy == true
            for (key, value) in item.display where key != "header" && key != "strip" && key != "media" { fields[key] = value }
            if let emoji = item.display["emoji"]?.asInt { fields["drawable"] = .record(["source": .string("menuEmoji:\(emoji)"), "width": .int(18), "height": .int(18)]) }
            if header { (fields["enabled"], fields["full"]) = (.bool(false), .bool(true)) }
            if let media = item.display["media"], case .record = media { (fields["row"], fields["media"], fields["label"]) = (.string("media"), media, .string(item.title)) }
            if let strip = item.display["strip"]?.asList { (fields["row"], fields["tiles"], fields["label"]) = (.string("strip"), .list(strip), .string(item.title)) }
            if let slider = item.slider { (fields["row"], fields["lottieOn"], fields["lottieOff"], fields["slider"], fields["label"]) = (.string("slider"), .string(slider.icon), .string(slider.iconOff), slider.record(line: sliderLine), .string(item.title)) }
            let inert = header || label || fields["row"] != nil
            var entry = LoomMenuEntry(title: item.title, enabled: item.enabled && !header, separator: item.separator, key: item.key, submenu: submenu, data: .record(LoomRecord(fields)), hovers: item.hovers && pick >= 0 && !inert)
            entry.picksWithSubmenu = picksWithSubmenu
            entry.inert = inert
            if !submenu.isEmpty { entry.source = level(item.reply) }
            return entry
        }
        return (items.map(entry), leaves)
    }

    public static func style(_ presentation: ColorPalette = theme.colors) -> LoomMenuPresenter.Style {
        let glass = System.liquidGlass, blur = System.blurEnabled
        let fill = presentation.backdropColor(nativeGlass: glass, blur: blur)
        let dark = presentation.isDark
        let skin = LoomSkinHost.menu
        let background = (dark ? skin?.night : skin?.day)?["background"].flatMap(LoomSkinMenuStyle.color)
        return LoomMenuPresenter.Style(backdrop: background != nil ? .veil : glass ? .glass : blur ? .blur : .veil, dark: dark,
                                       fill: background ?? fill.cgColor, cornerRadius: skin?.radius.map { CGFloat($0) } ?? LoomMenuPanel.cornerRadius,
                                       rim: skin == nil || LoomSkinHost.token("menuRim", screen: "ui.menu") != 0,
                                       consumeOutsideClick: LoomSkinHost.token("menuConsumeOutsideClick", screen: "ui.menu") == 1,
                                       keyboardSubmenus: LoomSkinHost.token("menuKeyboardSubmenus", screen: "ui.menu") == 1)
    }

    public static func skinState(dark: Bool) -> Value { LoomSkinHost.menu?.record(dark: dark) ?? .record(LoomRecord()) }

    public static func skinned(_ entries: [LoomMenuEntry]) -> [LoomMenuEntry] {
        guard let height = LoomSkinHost.menu?.itemHeight else { return entries }
        return entries.map { entry in
            var entry = entry
            entry.submenu = skinned(entry.submenu)
            if let load = entry.loadSubmenu { entry.loadSubmenu = { done in load { done(skinned($0)) } } }
            guard case var .record(fields) = entry.data, !entry.separator else { return entry }
            if fields["folderMark"] != nil, let cap = LoomSkinHost.token("menuFolderMaxHeight", screen: "ui.menu") { entry.menuHeightLimit = CGFloat(cap) }
            if fields["height"] == nil, fields["row"] == nil {
                fields["height"] = .int(height)
                entry.data = .record(fields)
            }
            return entry
        }
    }
}

public extension LoomView {
    private var menuPresentation: (event: NSEvent, view: NSView)? {
        guard let window = window else { return nil }
        if let anchor = menuAnchor { return (anchor.event, anchor.view) }
        if let pending = pendingMenu, pending.view === self, let event = pending.options.event, event.window === window {
            if let anchor = pending.options.anchor, anchor.window === window { return (event, anchor) }
            return (event, self)
        }
        if let event = menuEvent ?? pressTapEvent { return (event, self) }
        if LoomSkinHost.token("menuAtPointer", screen: "ui.menu") == 1, let event = activationEvent, event.window === window { return (event, self) }
        if let current = Platform.current.input.nativeEvent, current.window === window, current.type == .leftMouseDown || current.type == .rightMouseDown { return (current, self) }
        guard let element = activeElement else { return nil }
        let frame = self.rect(of: element)
        let point = convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
        guard let synthetic = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return nil }
        return (synthetic, self)
    }
    func withMenu(_ options: LoomMenuOptions, _ body: () -> Void) {
        let previous = pendingMenu
        pendingMenu = PendingMenu(view: self, options: options)
        defer { pendingMenu = previous }
        body()
    }

    private var menuIsShown: Bool {
        shownLoomMenu?.isShown == true || LoomMenuPresenter.isShown
    }

    func showMenu(_ items: [ContextMenuItem], event: NSEvent? = nil, appearance: ColorPalette? = nil,
                  topWindow: Window? = nil, sideWindow: Window? = nil, onClose: (() -> Void)? = nil) {
        guard !items.isEmpty, !menuIsShown, let presentation = event.map({ ($0, self as NSView) }) ?? menuPresentation else { return }
        let menu = LoomMenuHost.menu(items, presentation: appearance)
        menu.options.topWindow = topWindow
        menu.options.sideWindow = sideWindow
        if let onClose { menu.options.onClose = onClose }
        presentMenu(menu, at: presentation)
    }
    func showMenu(_ menu: LoomMenuHost, event: NSEvent? = nil) {
        guard let presentation = event.map({ ($0, self as NSView) }) ?? menuPresentation else { return }
        presentMenu(menu, at: presentation)
    }
    private func presentMenu(_ menu: LoomMenuHost, at presentation: (event: NSEvent, view: NSView)) {
        shownLoomMenu = menu
        LoomMenuHost.present(menu, event: presentation.event, for: presentation.view)
    }

    @discardableResult
    func showMenu(_ items: [LoomMenuItem], context: LoomUIContext, media: LoomNativeControlFactory?, hasIcon: (String) -> Bool, event: NSEvent? = nil, placement: Value = .null, hover: ((LoomMenuItem) -> Void)? = nil, slide: ((LoomMenuItem, Double, Bool) -> Void)? = nil, open: (() -> Void)? = nil, close: (() -> Void)? = nil, more: ((Value) -> Void)? = nil, pick: @escaping (LoomMenuItem) -> Void) -> LoomMenuPresenter? {
        let options = pendingMenu.flatMap { $0.view === self ? $0.options : nil }
        guard !items.isEmpty, !menuIsShown || options?.allowsNestedPresentation == true,
              let presentation = event.map({ ($0, options?.anchor ?? self) }) ?? menuPresentation,
              let document = LoomMenuDocument.document else { return nil }
        let palette = options?.presentation ?? PresentationTheme.current.colors
        let sliderLine = LoomMenuDocument.sliderLine(palette)
        let session = LoomDocumentMenuSession(view: self, leaves: [], sliderLine: sliderLine)
        let (entries, leaves) = LoomMenuDocument.entries(items, hasIcon: hasIcon, sliderLine: sliderLine, level: session.level)
        session.leaves = leaves
        let style = options?.style ?? LoomMenuDocument.style(palette)
        let follows = options?.context == nil && options?.presentation == nil && options?.style == nil
        let (presenter, measuredWidth) = LoomMenuDocument.presenter(entries, document: document, context: options?.context ?? context, style: style, followsTheme: follows) { document, context, state in
            LoomView(document: document, context: context, initialState: state, images: options?.images, media: media, layers: options?.layers, trust: .app)
        }
        var trigger = presentation.event
        if case let .record(position) = placement, let id = position["trailingAnchor"]?.asString, let button = element(id: id), let window {
            let width = measuredWidth(), frame = rect(of: button)
            let inset = width + LoomMenuSurface.inset - 18 - CGFloat(position["anchorX"]?.asDouble ?? 0)
            let point = NSPoint(x: LoomView.interfaceRightToLeft ? frame.maxX + inset : frame.minX - inset, y: frame.minY + CGFloat(position["anchorY"]?.asDouble ?? 0))
            presenter.anchorRect = window.convertToScreen(convert(frame, to: nil))
            trigger = NSEvent.mouseEvent(with: .leftMouseDown, location: convert(point, to: nil), modifierFlags: [], timestamp: trigger.timestamp, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) ?? trigger
        }
        if let options {
            var panel = options.topPanel
            if let view = panel?.view, let accessory = LoomMenuOptions.cursorAppearance(for: view) as? LoomMenuSizingAccessory,
               let width = accessory.panelWidth(for: measuredWidth()) {
                panel?.size.width = width
                view.setFrameSize(NSSize(width: width, height: view.frame.height))
            }
            presenter.topPanel = panel
            presenter.bottomAnchor = options.bottomAnchor
            presenter.blocksParentInput = options.blocksParentInput
            presenter.announceAccessibility = options.announceAccessibility
            presenter.betterInside = options.betterInside
        }
        presenter.rootSource = session
        presenter.morphOwner = presentation.view
        session.presenter = presenter
        presenter.onEvent = { name, args in name == "menuRow" && session.rowEvent(args, pick: pick, slide: slide) }
        if let more { presenter.onLoadMore = { [weak session] source in if let session { more(session.levelId(source)) } } }
        let shown = options?.onShow, closed = options?.onClose
        shownMenuSession = session
        shownMenuPresenters.append(presenter)
        let ok = presenter.bindAndShow(
            event: trigger,
            window: presentation.event.window ?? presentation.view.window,
            onShow: { shown?(); open?() },
            onClose: { closed?(); close?() },
            onCleanup: { [weak presenter] in
                shownMenuPresenters.removeAll { $0 === presenter }
                if shownMenuSession === session { shownMenuSession = nil }
            },
            shouldPick: { index in session.leaves.indices.contains(index) ? session.leaves[index].picks : true },
            onPick: { index in if session.leaves.indices.contains(index) { pick(session.leaves[index]) } },
            onHover: hover.map { hover in { index in if session.leaves.indices.contains(index) { hover(session.leaves[index]) } } }
        )
        guard ok else {
            shownMenuPresenters.removeAll { $0 === presenter }
            shownMenuSession = nil
            return nil
        }
        return presenter
    }
}

public extension LoomView {
    @discardableResult
    func updateMenu(_ items: [LoomMenuItem], hasIcon: (String) -> Bool) -> Bool {
        guard let session = shownMenuSession, session.view === self, let presenter = session.presenter, !presenter.isClosed else { return false }
        let (entries, leaves) = LoomMenuDocument.entries(items, hasIcon: hasIcon, sliderLine: session.sliderLine, level: session.level)
        session.leaves = leaves
        session.update(LoomMenuDocument.skinned(entries), in: presenter)
        return true
    }
}

public extension LoomScreenController {
    func showMenu(_ items: [ContextMenuItem]) { loomView?.showMenu(items) }
}
