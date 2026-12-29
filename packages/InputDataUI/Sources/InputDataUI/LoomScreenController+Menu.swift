import ColorPalette; import PlatformServices
import Foundation
import Colors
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
    weak var view: LoomView?, presenter: LoomMenuPresenter?
    var leaves: [LoomMenuItem]
    private var scrubbing: Set<Int> = []
    private var levels: [Value: LoomDocumentMenuLevel] = [:]

    init(view: LoomView?, leaves: [LoomMenuItem]) { (self.view, self.leaves) = (view, leaves) }

    func level(_ id: Value) -> LoomDocumentMenuLevel {
        let level = levels[id] ?? LoomDocumentMenuLevel(id: id)
        levels[id] = level
        return level
    }

    func levelId(_ source: AnyObject?) -> Value { (source as? LoomDocumentMenuLevel)?.id ?? .null }

    func update(_ entries: [LoomMenuEntry], in presenter: LoomMenuPresenter) {
        presenter.update(source: self, entries: entries)
        func walk(_ entry: LoomMenuEntry) {
            guard !entry.submenu.isEmpty else { return }
            if let source = entry.source { presenter.update(source: source, entries: entry.submenu) }
            entry.submenu.forEach(walk)
        }
        entries.forEach(walk)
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
                let moved = LoomMenuSlider(min: slider.min, max: slider.max, value: value, mid: slider.mid, icon: slider.icon, iconOff: slider.iconOff)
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
    public var event: PlatformInputEvent?
    public var topPanel: LoomMenuPresenter.TopPanel?
    public var bottomAnchor: Bool, betterInside: Bool
    public var blocksParentInput = false, allowsNestedPresentation = false
    public weak var anchor: PlatformHost?
    public var onShow: (() -> Void)?, onClose: (() -> Void)?
    public var announceAccessibility: ((LoomView) -> Void)?
    public var context: LoomUIContext?, style: LoomMenuPresenter.Style?, presentation: ColorPalette?
    public var images: LoomImageSource?, layers: LoomHostedLayerFactory?

    public init(event: PlatformInputEvent? = nil, topPanel: LoomMenuPresenter.TopPanel? = nil, bottomAnchor: Bool = false, anchor: PlatformHost? = nil, betterInside: Bool = false) {
        (self.event, self.topPanel, self.bottomAnchor) = (event, topPanel, bottomAnchor)
        (self.anchor, self.betterInside) = (anchor, betterInside)
    }

    public init(_ menu: LoomMenuHost, event: PlatformInputEvent?, anchor: PlatformHost? = nil) {
        self.init(event: event, topPanel: menu.options.topWindow.flatMap(LoomMenuOptions.topPanel), bottomAnchor: menu.options.bottomAnchor, anchor: anchor, betterInside: menu.options.betterInside)
        (onShow, onClose) = ({ menu.options.onShow?() }, { menu.options.onClose?() })
    }

    private final class Accessory {
        let owner: AnyObject, appear: () -> ((CGPoint) -> Void)?
        init(_ owner: AnyObject, _ appear: @escaping () -> ((CGPoint) -> Void)?) { (self.owner, self.appear) = (owner, appear) }
    }

    public static func setCursorAppearance(_ owner: AnyObject, for view: LoomView, appear: @escaping () -> ((CGPoint) -> Void)?) {
        Hosts.current.attach(Accessory(owner, appear), to: view)
    }

    public static func cursorAppearance(for view: PlatformHost) -> AnyObject? {
        ((view as? LoomView).flatMap(Hosts.current.accessory) as? Accessory)?.owner
    }

    public static func topPanel(_ window: PlatformWindow) -> LoomMenuPresenter.TopPanel? {
        guard let host = window.contentHost?.subhosts.first, let view = host as? LoomHost else { return nil }
        let accessory = (host as? LoomView).flatMap(Hosts.current.accessory) as? Accessory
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
    public static func hex(_ color: PlatformColor) -> String { LoomColorHex.clampedSRGB(color) }

    public func records(_ items: [ContextMenuItem]) -> Value? {
        var handlers: [() -> Void] = [], hovers: [Int: () -> Void] = [:]
        var rejection: String?
        func reject(_ item: ContextMenuItem, _ reason: String) -> [Value]? { rejection = "\(item.title): \(reason)"; return nil }
        func register(_ item: ContextMenuItem) -> Int {
            handlers.append { [handler = item.handler] in if item.isEnabled && !item.isHidden { handler?() } }
            return handlers.count - 1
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
        guard let list = convert(items) else { self.rejection = rejection; return nil }
        (self.handlers, self.hovers, self.rejection) = (handlers, hovers, nil)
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
        guard let hover = id.asInt.flatMap({ hovers[$0] }) else { return false }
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

    static func presenter(_ entries: [LoomMenuEntry], document: Document, context base: LoomUIContext, style: LoomMenuPresenter.Style, followsTheme: Bool, glass: Bool = false, mode: LoomMenuPresenter.AppearMode = .click, maxHeight: CGFloat? = nil, make: @escaping (Document, LoomUIContext, [String: Value]) -> LoomView) -> (LoomMenuPresenter, () -> CGFloat) {
        var context = styled(base), skin = skinState(dark: style.dark), panel = style
        if glass { (panel.backdrop, panel.fill) = (.glass, PlatformColor.clear.cgColor) }
        let levels = NSHashTable<LoomView>.weakObjects()
        if followsTheme {
            context.theme.colors["menuBackground"] = style.fill
            panel.fill = PlatformColor.clear.cgColor
        }
        var current = document, prepared: LoomView?
        let rows = skinned(entries)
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
                guard let base = InputDataUIHooks.loomEnvironment(theme)?.refreshTheme() ?? LoomAppMenuHooks.context?(theme) else { return }
                context = styled(LoomSkinHost.typography(base))
                context.theme.colors["menuBackground"] = Self.style().fill
                skin = skinState(dark: theme.colors.isDark)
                for view in levels.allObjects {
                    view.set("skin", skin)
                    view.update(theme: context)
                    Hosts.current.setAppearance(theme.colors.appearance, of: view.window)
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

    public static func entries(_ items: [LoomMenuItem], hasIcon: (String) -> Bool, level: @escaping (Value) -> AnyObject? = { _ in nil }) -> (entries: [LoomMenuEntry], leaves: [LoomMenuItem]) {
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
            if let slider = item.slider { (fields["row"], fields["lottieOn"], fields["lottieOff"], fields["slider"], fields["label"]) = (.string("slider"), .string(slider.icon), .string(slider.iconOff), slider.record, .string(item.title)) }
            let inert = header || label || fields["row"] != nil
            var entry = LoomMenuEntry(title: item.title, enabled: item.enabled && !header, separator: item.separator, key: item.key, submenu: submenu, data: .record(LoomRecord(fields)), hovers: item.hovers && pick >= 0 && !inert)
            (entry.picksWithSubmenu, entry.inert) = (picksWithSubmenu, inert)
            if !submenu.isEmpty { entry.source = level(item.reply) }
            return entry
        }
        return (items.map(entry), leaves)
    }

    public static func style(_ presentation: ColorPalette = theme.colors) -> LoomMenuPresenter.Style {
        let glass = Platform.current.glass.enabled, blur = Platform.current.glass.blurEnabled, dark = presentation.isDark
        let fill = presentation.backdropColor(nativeGlass: glass, blur: blur)
        let skin = LoomSkinHost.menu
        let background = (dark ? skin?.night : skin?.day)?["background"].flatMap(LoomSkinMenuStyle.color)
#if os(macOS)
        let submenus = LoomSkinHost.token("menuKeyboardSubmenus", screen: "ui.menu") == 1
        let consumeOutsideClick = LoomSkinHost.token("menuConsumeOutsideClick", screen: "ui.menu") == 1
#else
        let submenus = true
        let consumeOutsideClick = (LoomSkinHost.token("menuConsumeOutsideClick", screen: "ui.menu") ?? 1) != 0
#endif
        return LoomMenuPresenter.Style(backdrop: background != nil ? .veil : glass ? .glass : blur ? .blur : .veil, dark: dark, fill: background ?? fill.cgColor, cornerRadius: skin?.radius.map { CGFloat($0) } ?? LoomMenuPanel.cornerRadius, rim: skin == nil || LoomSkinHost.token("menuRim", screen: "ui.menu") != 0, consumeOutsideClick: consumeOutsideClick, keyboardSubmenus: submenus)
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

struct LoomMenuButton {
    let frame: CGRect, layers: [LoomKeyframeTarget]

    init?(_ view: LoomView, event: PlatformInputEvent) {
        guard Platform.current.glass.enabled, event.hostWindow === view.window, view.menuEvent == nil,
              event.kind == .mouseDown || event.kind == .mouseUp, !event.modifiers.contains(.control) else { return nil }
        let point = view.convert(event.locationInWindow, from: nil)
        guard let hit = view.pressHit(at: point)?.target ?? view.interactiveElement(at: point),
              hit.kind == .button || hit.style.accessibilityRole == "button" || hit.style.onTap != nil else { return nil }
        let bounds = view.pageRect(id: hit.style.id) ?? view.rect(of: hit)
        guard bounds.contains(point), !bounds.isEmpty else { return nil }
        let glass = view.hitID(at: point) { id in
            guard case let .record(effect) = view.visualStyle(ofElement: id)?.backdrop, effect["material"]?.text == "glass",
                  let rect = view.pageRect(id: id), rect.contains(bounds) else { return false }
            return min(rect.width, rect.height) <= max(bounds.width, bounds.height) * 2
        }
        let id = glass ?? hit.style.id
        frame = glass.flatMap { view.pageRect(id: $0) } ?? bounds
        let named = id.isEmpty ? [] : view.attachmentLayers(id: id)
        layers = named.isEmpty ? view.pressTarget(at: point, includingTaps: true)?.layer.map { [$0] } ?? [] : named
    }
}

public extension LoomView {
    private var menuPresentation: (event: PlatformInputEvent, view: PlatformHost)? {
        guard let window = window else { return nil }
        if let anchor = menuAnchor { return (anchor.event, anchor.view) }
        if let pending = pendingMenu, pending.view === self, let event = pending.options.event, event.hostWindow === window {
            return (event, pending.options.anchor.flatMap { $0.hostWindow === window ? $0 : nil } ?? self)
        }
        if let event = (menuEvent as LoomInputEvent? ?? pressTapEvent)?.platformEvent { return (event, self) }
        if LoomSkinHost.token("menuAtPointer", screen: "ui.menu") == 1, let event = (activationEvent as LoomInputEvent?)?.platformEvent, event.hostWindow === window { return (event, self) }
        if let current = Platform.current.input.currentEvent, current.hostWindow === window, current.kind == .mouseDown || current.kind == .rightMouseDown { return (current, self) }
        if let element = activeElement { return centeredMenuEvent(in: rect(of: element)).map { ($0, self) } }
        return (activationEvent as LoomInputEvent?)?.platformEvent.flatMap { $0.hostWindow === window ? ($0, self) : nil }
    }
    func withMenu(_ options: LoomMenuOptions, _ body: () -> Void) {
        let previous = pendingMenu; pendingMenu = PendingMenu(view: self, options: options)
        defer { pendingMenu = previous }
        body()
    }

    private var menuIsShown: Bool { shownLoomMenu?.isShown == true || LoomMenuPresenter.isShown }

    func showMenu(_ items: [ContextMenuItem], event: PlatformInputEvent? = nil, appearance: ColorPalette? = nil,
                  topWindow: PlatformWindow? = nil, sideWindow: PlatformWindow? = nil, onClose: (() -> Void)? = nil) {
        guard !items.isEmpty, !menuIsShown else { return }
        let menu = LoomMenuHost.menu(items, presentation: appearance, topWindow: topWindow)
        (menu.options.sideWindow, menu.options.onClose) = (sideWindow, onClose)
        showMenu(menu, event: event)
    }
    func showMenu(_ menu: LoomMenuHost, event: PlatformInputEvent? = nil) {
        guard let presentation = event.map({ ($0, self as PlatformHost) }) ?? menuPresentation else { return }
        if event == nil, let id = menuAnchor?.glassID { menu.options.glassAnchor = id }
        shownLoomMenu = menu
        LoomMenuHost.present(menu, event: presentation.event, for: presentation.view)
    }

    @discardableResult
    func showMenu(_ items: [LoomMenuItem], context: LoomUIContext, media: LoomNativeControlFactory?, hasIcon: (String) -> Bool, event: PlatformInputEvent? = nil, placement: Value = .null, hover: ((LoomMenuItem) -> Void)? = nil, slide: ((LoomMenuItem, Double, Bool) -> Void)? = nil, open: (() -> Void)? = nil, close: (() -> Void)? = nil, more: ((Value) -> Void)? = nil, pick: @escaping (LoomMenuItem) -> Void) -> LoomMenuPresenter? {
        let options = pendingMenu.flatMap { $0.view === self ? $0.options : nil }
        let position: LoomRecord = if case let .record(fields) = placement { fields } else { LoomRecord() }
        let glassAnchor = position["glassAnchor"]?.asString ?? menuAnchor?.glassID
        let source = (menuAnchor?.view ?? options?.anchor ?? self).menuRoot ?? self
        let explicit = glassAnchor.flatMap { id in source.element(id: id).map { source.rect(of: $0) } ?? source.frame(ofElement: id) }
        guard !items.isEmpty, !menuIsShown || options?.allowsNestedPresentation == true,
              let presentation = event.map({ (event: $0, view: options?.anchor ?? self) }) ?? menuPresentation ?? explicit.flatMap({ source.centeredMenuEvent(in: $0) }).map({ (event: $0, view: source as PlatformHost) }),
              let document = LoomMenuDocument.document else { return nil }
        let button = glassAnchor == nil ? LoomMenuButton(source, event: presentation.event) : nil
        let buttonFrame = explicit ?? button?.frame
        let session = LoomDocumentMenuSession(view: self, leaves: []), entries: [LoomMenuEntry]
        (entries, session.leaves) = LoomMenuDocument.entries(items, hasIcon: hasIcon, level: session.level)
        let own = LoomScreenController.owner(of: self).map { $0.overridden($0.environment.context) } ?? context, dark = own.theme.isDark && !PresentationTheme.current.colors.isDark
        let style = options?.style ?? LoomMenuDocument.style(options?.presentation ?? (dark ? darkAppearance.colors : PresentationTheme.current.colors))
        let glass = Platform.current.glass.enabled && buttonFrame != nil
        let follows = !glass && options?.context == nil && options?.presentation == nil && options?.style == nil && !dark
        let (presenter, measuredWidth) = LoomMenuDocument.presenter(entries, document: document, context: options?.context ?? (dark ? own : context), style: style, followsTheme: follows, glass: glass) { [images] document, context, state in
            LoomView(document: document, context: context, initialState: state, images: options?.images ?? images, media: media, layers: options?.layers, trust: .app)
        }
        var trigger = presentation.event
        if let frame = buttonFrame ?? position["trailingAnchor"]?.asString.flatMap({ source.element(id: $0) }).map({ source.rect(of: $0) }), let window = source.window as? HandlerWindow {
            let inset = measuredWidth() + LoomMenuSurface.inset - 18 - (buttonFrame == nil ? CGFloat(position["anchorX"]?.asDouble ?? 0) : frame.width)
            let y = buttonFrame == nil ? frame.minY + CGFloat(position["anchorY"]?.asDouble ?? 0) : glass ? frame.minY : frame.maxY
            let point = CGPoint(x: LoomView.interfaceRightToLeft ? frame.maxX + inset : frame.minX - inset, y: y)
            presenter.anchorRect = window.convertToScreen(source.convert(frame, to: nil))
            presenter.staysAtTrigger = glass
            trigger = Platform.current.input.pointerEvent(.mouseDown, at: source.convert(point, to: nil), in: window) ?? trigger
        } else if let center = position["firstSeparatorCenter"]?.asInt, let window = trigger.hostWindow,
                  LoomSkinHost.token("menuAtPointer", screen: "ui.menu") == 1, let menu = LoomSkinHost.menu, let height = menu.itemHeight {
            var point = convert(trigger.locationInWindow, from: nil)
            point.y -= CGFloat((menu.padding ?? 5) + height + center)
            trigger = Platform.current.input.pointerEvent(.rightMouseDown, at: convert(point, to: nil), in: window) ?? trigger
        }
        if let options {
            var panel = options.topPanel
            if let view = panel?.view as? PlatformHost, let accessory = LoomMenuOptions.cursorAppearance(for: view) as? LoomMenuSizingAccessory,
               let width = accessory.panelWidth(for: measuredWidth()) {
                panel?.size.width = width
                panel?.view.frame.size.width = width
            }
            presenter.topPanel = panel
            (presenter.bottomAnchor, presenter.betterInside) = (options.bottomAnchor, options.betterInside)
            (presenter.blocksParentInput, presenter.announceAccessibility) = (options.blocksParentInput, options.announceAccessibility)
        }
        (presenter.rootSource, session.presenter) = (session, presenter)
        presenter.anchor(to: presentation.view)
        presenter.onEvent = { name, args in name == "menuRow" && session.rowEvent(args, pick: pick, slide: slide) }
        if let more { presenter.onLoadMore = { [weak session] source in if let session { more(session.levelId(source)) } } }
        shownMenuSession = session
        shownMenuPresenters.append(presenter)
        let cleanup = { [weak presenter] in
            shownMenuPresenters.removeAll { $0 === presenter }
            if shownMenuSession === session { shownMenuSession = nil }
        }
        let ok = presenter.bindAndShow(
            event: trigger, entries: entries, window: presentation.event.hostWindow ?? presentation.view.hostWindow, surface: glass ? source : nil, glassAnchor: glassAnchor, button: button,
            onShow: { [shown = options?.onShow] in shown?(); open?() }, onClose: { [closed = options?.onClose] in closed?(); close?() }, onCleanup: cleanup,
            shouldPick: { index in session.leaves.indices.contains(index) ? session.leaves[index].picks : true },
            onPick: { index in if session.leaves.indices.contains(index) { pick(session.leaves[index]) } },
            onHover: hover.map { hover in { index in if session.leaves.indices.contains(index) { hover(session.leaves[index]) } } }
        )
        guard ok else { cleanup(); return nil }
        return presenter
    }

    @discardableResult
    func updateMenu(_ items: [LoomMenuItem], hasIcon: (String) -> Bool) -> Bool {
        guard let session = shownMenuSession, session.view === self, let presenter = session.presenter, !presenter.isClosed else { return false }
        let menu = LoomMenuDocument.entries(items, hasIcon: hasIcon, level: session.level)
        session.leaves = menu.leaves
        session.update(LoomMenuDocument.skinned(menu.entries), in: presenter)
        return true
    }
}

public extension PlatformHost {
    internal var menuRoot: LoomView? { self as? LoomView ?? parentHost as? LoomView }
    func centeredMenuEvent(in rect: CGRect? = nil) -> PlatformInputEvent? {
        guard let window = hostWindow else { return nil }
        let rect = rect ?? bounds, location = point(CGPoint(x: rect.midX, y: rect.midY), toHost: nil)
        return Platform.current.input.pointerEvent(.mouseDown, at: location, in: window)
    }
}

private weak var returningMenu: PlatformAuxiliaryWindow?
extension LoomMenuPresenter {
    func presentSurface(in source: LoomView, anchor: String?, buttonSource: LoomMenuButton?, view: LoomView, entries: [LoomMenuEntry]) {
        guard let anchorRect, let menuFrame, let slot = (windows.first as? PlatformWindow)?.contentHost?.subhosts.first, let panel = slot as? LoomKeyframeTarget else { return }
        (slot.subhosts.first as? LoomPlatformView)?.layer?.sublayers?.first { $0 is LoomMenuShadowLayer }?.isHidden = true
        let frame = menuFrame.insetBy(dx: LoomMenuSurface.inset, dy: LoomMenuSurface.inset)
        let button = CGRect(x: anchorRect.minX - frame.minX, y: frame.maxY - anchorRect.maxY, width: anchorRect.width, height: anchorRect.height)
        let target = CGRect(origin: .zero, size: frame.size), rows = entries.indices.filter { !entries[$0].separator }
        guard let first = rows.first, let item = view.element(id: "menu.\(first)") else { return }
        let row = view.rect(of: item)
        guard row.height > 0, target.width > 0, target.height > 0 else { return }
        var settings = LoomSurfaceMenuSettings()
        (settings.rowHeight, settings.rowInset) = (row.height, CGSize(width: row.minX, height: row.minY))
        var menu = LoomSurfaceMenu(source: button, destination: target, destinationRadius: style.cornerRadius, rowCount: rows.count,
                                   reducesMotion: Platform.current.accessibility.reduceMotion, settings: settings)
        func play(_ root: LoomView, completion: (() -> Void)? = nil) {
            var sample = menu, frames = [menu.frame]
            repeat { sample.advance(by: 1.0 / 120); frames.append(sample.frame) } while !sample.isAtRest && frames.count < LoomKeyframes.maxFrames
            let duration = sample.time - menu.time, shapes = frames.map { $0.morph.shape }
            let tracks: [String: [Double]] = ["x": frames.map { $0.morph.source.center.x - button.midX }, "y": frames.map { $0.morph.source.center.y - button.midY },
                          "scale": frames.map { $0.morph.source.scale }, "opacity": frames.map { $0.sourceOpacity * $0.sourceContentOpacity }]
            if let buttonSource {
                let animation = LoomKeyframes(values: tracks, duration: duration)
                let options = LoomKeyframeMirrorOptions(maximumDuration: duration, maximumRepeats: 1, holdsLastFrame: menu.isPresented)
                for layer in buttonSource.layers { layer.applyKeyframes(animation, options, completion: nil) }
            } else {
                var state = tracks.mapValues { Value.list($0.map(Value.double)) }
                state["alpha"] = state.removeValue(forKey: "opacity")
                (state["anchor"], state["open"], state["run"], state["duration"]) = (.string(anchor ?? ""), .bool(menu.isPresented), .double(menu.time), .double(duration))
                root.set("menuMotion", .record(state))
                root.updateNow()
            }
            let motion = LoomKeyframes(values: [
                "x": shapes.map { $0.center.x - target.midX }, "y": shapes.map { $0.center.y - target.midY },
                "scaleX": shapes.map { $0.size.width / target.width }, "scaleY": shapes.map { $0.size.height / target.height },
                "maskWidth": [target.width, target.width], "maskHeight": [target.height, target.height],
                "maskRadius": shapes.map { $0.scale > 0 ? $0.radius / $0.scale : 0 },
                "opacity": frames.map { $0.showsMenu ? $0.menuOpacity * min(1, max(0, $0.morph.retention)) : 0 }
            ], duration: duration)
            let ink = LoomKeyframes(values: ["opacity": frames.map { $0.menuContentOpacity }, "scale": frames.map { $0.morph.lensScale },
                                              "blur": frames.map { $0.morph.lensBlur }], duration: duration)
            let options = LoomKeyframeMirrorOptions(maximumDuration: duration, maximumRepeats: 1, maximumBlur: menu.morph.settings.lensBlurRadius, holdsLastFrame: !menu.isPresented, completesWhenCut: true)
            panel.applyKeyframes(motion, options, completion: completion)
            view.applyKeyframes(ink, options, completion: nil)
        }
        returningMenu?.hide()
        menu.open()
        play(source)
        let start = ProcessInfo.processInfo.systemUptime, closed = onClose
        func advance() { menu.advance(by: ProcessInfo.processInfo.systemUptime - start - menu.time) }
        view.onHostPrimaryPointer = { [weak view] event, point in
            guard let view, let kind = event.platformEvent?.kind else { return false }
            advance()
            let hit = rows.firstIndex { i in view.element(id: "menu.\(i)").map { view.rect(of: $0).contains(point) } == true }
            let local = hit.map { CGPoint(x: point.x, y: row.midY + CGFloat($0) * row.height) } ?? point
            switch kind {
            case .mouseDown: menu.pointerDown(at: local)
            case .mouseDragged: view.mouseExited(with: event); menu.pointerMoved(to: local)
            case .mouseUp:
                view.set("selected", .int(-1)); view.mouseMoved(with: event)
                guard let hit, entries[rows[hit]].enabled else { menu.pointerCancelled(); return true }
                if !entries[rows[hit]].submenu.isEmpty {
                    menu.pointerCancelled(); view.onEmit?("menuOpen", [.int(rows[hit])]); return true
                }
                menu.pointerUp(at: local)
                for case let .selected(index) in menu.takeEvents() { view.onEmit?("menuPick", [.int(rows[index])]) }
                return true
            default: return false
            }
            view.set("selected", .int(hit == nil ? -1 : menu.highlightedRow.map { rows[$0] } ?? -1))
            return true
        }
        onClose = { [weak source, weak self] in
            self?.onClose = nil
            view.onHostPrimaryPointer = nil
            defer { closed?() }
            guard let source else { return }
            advance(); menu.dismiss()
            guard let window = Platform.current.application.makeAuxiliaryWindow(.effect, contentRect: menuFrame, title: ""),
                  let host = window.contentHost else { return play(source) }
            host.attachSlot(slot, below: nil)
            slot.frame = host.bounds
            (window.owner, returningMenu) = (source.hostWindow, window)
            play(source) { window.owner = nil; window.hide() }
            window.show(makingKey: false)
        }
    }
}
