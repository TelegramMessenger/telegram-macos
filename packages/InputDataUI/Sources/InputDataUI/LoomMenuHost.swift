import Foundation
import LoomCore
import LoomUI
import PlatformServices; import Colors
import TelegramTheme
import ColorPalette
import Localization
import LoomTelegram
import SwiftSignalKit
public extension ContextMenuItem {
    var documentSubmenu: LoomMenuHost? {
        get { childMenu as? LoomMenuHost }
        set {
            guard documentSubmenu !== newValue else { return }
            if documentSubmenu?.parentItem === self { documentSubmenu?.parentItem = nil }
            childMenu = newValue
            newValue?.parentItem = self
            redraw()
        }
    }
}
public final class LoomMenuHost: ContextMenuSource {
    public var options: Options
    public var presentation: ColorPalette { options.presentation ?? PresentationTheme.current.colors }
    public var name = ""
    public var isShown = false
    public fileprivate(set) weak var parentItem: ContextMenuItem?
    var supermenu: LoomMenuHost? { parentItem?.owningMenu as? LoomMenuHost }
    public var loadMore: (() -> Void)?
    public var asyncItemsProvider: ((@escaping ([ContextMenuItem]) -> Void) -> Disposable)?
    var loading: Disposable?
    var loaded: (() -> Void)?
    var changed: ((LoomMenuHost) -> Void)?
    public func refresh() { changed?(self) }
    public var items: [ContextMenuItem] = [] {
        didSet {
            if ContextMenuItem.disposeContextObject == nil { ContextMenuItem.disposeContextObject = { ($0 as? Disposable)?.dispose() } }
            let current = Set(items.map(ObjectIdentifier.init))
            for row in oldValue where row.owningMenu === self && !current.contains(ObjectIdentifier(row)) { row.owningMenu = nil }
            for row in items where row.owningMenu !== self { row.owningMenu = self }
            changed?(self)
        }
    }
    public init(options: Options = Options()) { self.options = options }
    deinit { loading?.dispose() }
    public static var bundle: Bundle { .module }
    public struct Options {
        public var presentation: ColorPalette?
        public var betterInside = false, bottomAnchor = false, blocksParentInput = false
        public var trailingAnchor: CGPoint?
        public weak var glassSource: LoomView?
        public var glassAnchor: String?
        public var glassFrame: CGRect?
        public var images: LoomImageSource?
        public var topWindow: PlatformWindow?, sideWindow: PlatformWindow?
        public var onShow: (() -> Void)?, onClose: (() -> Void)?
        public init(presentation: ColorPalette? = nil, betterInside: Bool = false, bottomAnchor: Bool = false) {
            (self.presentation, self.betterInside, self.bottomAnchor) = (presentation, betterInside, bottomAnchor)
        }
    }

    private struct Key: Hashable { let id: String, bundle: ObjectIdentifier }

    private static var screens: [Key: LoomEmbeddedScreen] = [:]
    private static var readers: [Key: LoomRule] = [:]
    private static var palette: (colors: ColorPalette, context: LoomUIContext)?

    @discardableResult
    public static func show(_ id: String, bundle: Bundle, data: Value, event: PlatformInputEvent, for anchor: PlatformHost, account: AnyObject? = nil, options: Options = Options(), pick: @escaping (String, [Value]) -> Void) -> Bool {
        guard let window = anchor.hostWindow, event.hostWindow == nil || event.hostWindow === window, let screen = screen(id, bundle: bundle, account: account) else { return false }
        var menuOptions = LoomMenuOptions(event: event, topPanel: options.topWindow.flatMap(LoomMenuOptions.topPanel), bottomAnchor: options.bottomAnchor, anchor: anchor, betterInside: options.betterInside)
        (menuOptions.blocksParentInput, menuOptions.images) = (options.blocksParentInput, options.images)
        (menuOptions.onShow, menuOptions.onClose, menuOptions.presentation) = (options.onShow, options.onClose, options.presentation)
        if let presentation = options.presentation, presentation != theme.colors {
            guard let context = paletteContext(presentation) else { return false }
            menuOptions.context = context
            menuOptions.style = LoomMenuDocument.style(presentation)
        }
        let view = screen.view
        let host = window.contentHost ?? anchor
        if view.superview !== host {
            view.removeFromSuperview()
            view.frame = .zero
            view.isHidden = true
            host.attachSlot(view, below: nil)
        }
        screen.onEvent = pick
        var handled = false
        view.withMenu(menuOptions) {
            handled = screen.handle("menu", [data])
        }
        return handled
    }

    @discardableResult
    public static func show(_ id: String, bundle: Bundle, data: [String: Value], event: PlatformInputEvent, for anchor: PlatformHost, account: AnyObject? = nil, options: Options = Options(), pick: @escaping (String) -> Void) -> Bool {
        show(id, bundle: bundle, data: .record(LoomRecord(data)), event: event, for: anchor, account: account, options: options) { _, args in
            guard let id = args.first?.asString else { return }
            pick(id)
        }
    }

    public static func rows(_ id: String, bundle: Bundle, data: Value, handler: String = "menu") -> Value { evaluate(id, bundle: bundle, handler: handler, arguments: [data], slot: "items") ?? .list([]) }

    public static func evaluate(_ id: String, bundle: Bundle, handler: String, arguments: [Value], slot: String = "result") -> Value? { runtime(id, bundle: bundle)?.run(handler, arguments, reading: slot) }

    public static func items(_ id: String, bundle: Bundle, data: Value, handler: String = "menu", custom: (LoomRecord) -> [ContextMenuItem] = { _ in [] }, pick: @escaping (Value) -> Void) -> [ContextMenuItem] {
        items(rows(id, bundle: bundle, data: data, handler: handler), custom: custom, pick: pick)
    }

    public static func present(_ items: [ContextMenuItem], event: PlatformInputEvent, for anchor: PlatformHost, presentation: ColorPalette? = nil, topWindow: PlatformWindow? = nil, sideWindow: PlatformWindow? = nil, bottomAnchor: Bool = false, prepare: (LoomMenuHost) -> Void = { _ in }) {
        let menu = menu(items, presentation: presentation, bottomAnchor: bottomAnchor, topWindow: topWindow)
        menu.options.sideWindow = sideWindow
        prepare(menu)
        present(menu, event: event, for: anchor)
    }

    public static func present(_ menu: LoomMenuHost, event: PlatformInputEvent, for anchor: PlatformHost) {
        guard !menu.isShown, LoomAppMenuHooks.customPresenter?(menu, LoomMenuOptions(menu, event: event, anchor: anchor)) != true else { return }
        LoomAppMenu(menu: menu).show(event: event, view: anchor)
    }

    public static func menu(_ items: [ContextMenuItem], presentation: ColorPalette? = nil, betterInside: Bool = false, bottomAnchor: Bool = false, topWindow: PlatformWindow? = nil) -> LoomMenuHost {
        let menu = LoomMenuHost(options: Options(presentation: presentation, betterInside: betterInside, bottomAnchor: bottomAnchor))
        (menu.options.topWindow, menu.items) = (topWindow, items)
        return menu
    }

    public static func editingItems(_ commands: [PlatformTextCommand]) -> [ContextMenuItem] {
        commands.flatMap { command -> [ContextMenuItem] in
            let title: String = switch command.kind {
            case let .correction(word): word
            case .ignoreSpelling: L.richTextEditor.menuIgnoreSpelling
            case .learnSpelling: L.richTextEditor.menuLearnSpelling
            case .cut: L.richTextEditor.menuCut
            case .copy: L.richTextEditor.menuCopy
            case .paste: L.richTextEditor.menuPaste
            case .selectAll: L.richTextEditor.menuSelectAll
            case .checkSpelling: L.generalSettings.spellingCheckWhileTyping
            case .correctSpelling: L.generalSettings.spellingCheckSpellingAutomatically
            }
            let checked = command.kind == .checkSpelling(isOn: true) || command.kind == .correctSpelling(isOn: true)
            let row = ContextMenuItem(title, handler: command.perform, state: checked ? .on : nil)
            switch command.kind {
            case .ignoreSpelling, .checkSpelling: return [ContextMenuItem.separator(), row]
            case .learnSpelling: return [row, ContextMenuItem.separator()]
            default: return [row]
            }
        }
    }

    public static func items(_ rows: Value, custom: (LoomRecord) -> [ContextMenuItem] = { _ in [] }, pick: @escaping (Value) -> Void) -> [ContextMenuItem] {
        items(rows, natives: [:], images: nil, custom: custom, pick: pick)
    }

    static func items(_ rows: Value, natives: [String: Any], images: LoomImageSource?, custom: (LoomRecord) -> [ContextMenuItem] = { _ in [] }, pick: @escaping (Value) -> Void) -> [ContextMenuItem] {
        (rows.asList ?? []).flatMap { row -> [ContextMenuItem] in
            if case let .string(title) = row { return [ContextMenuItem(title)] }
            guard case let .record(fields) = row else { return [] }
            if fields["separator"]?.isTruthy == true { return [ContextMenuItem.separator()] }
            if let kind = fields["custom"], kind != .null { return custom(fields) }
            let entry = item(fields, natives: natives, images: images, custom: custom, pick: pick)
            return fields["omitEmpty"]?.isTruthy == true && entry.documentSubmenu?.items.isEmpty != false ? [] : [entry]
        }
    }

    private static func returnKeyModifiers(_ key: String) -> PlatformModifierFlags? {
        guard key.count > 1, key.hasSuffix("↩") else { return nil }
        let flags: [Character: PlatformModifierFlags] = ["⌃": .control, "⌥": .option, "⇧": .shift, "⌘": .command]
        var modifiers: PlatformModifierFlags = []
        for symbol in key.dropLast() {
            guard let flag = flags[symbol] else { return nil }
            modifiers.insert(flag)
        }
        return modifiers
    }

    static func item(_ fields: LoomRecord, natives: [String: Any] = [:], images: LoomImageSource? = nil, custom: (LoomRecord) -> [ContextMenuItem], pick: @escaping (Value) -> Void) -> ContextMenuItem {
        let title = fields["title"]?.text ?? "", id = fields["id"] ?? .null
        let shortcut = fields["key"]?.asString ?? ""
        let key = ContextMenuItem.KeyEquiavalent(rawValue: shortcut) ?? .none
        let wrap = fields["wrap"]?.asInt ?? 0
        let subtitle = fields["subtitle"]?.asString
        let titleSpans = subtitle == nil ? nil : rows("ui.menu", bundle: .module, data: .record(fields), handler: "subtitleTitle")
        let shown = titleSpans.map(LoomSpans.plainText) ?? title
        let handler: (() -> Void)? = id == .null || fields["slider"] != nil ? nil : { pick(id) }
        let display = fields.filter { !itemKeys.contains($0.key) && $0.value != .null }
        let state: ContextMenuItem.State? = fields["checked"]?.isTruthy == true ? .on : nil
        let removeTail = (fields["tail"].map { $0 == .null || $0.isTruthy } ?? true) && subtitle == nil
        let width = wrap > 0 ? CGFloat(wrap) : nil
        let locked = fields["lock"]?.isTruthy == true, destructive = fields["destructive"]?.isTruthy == true
        let icon = fields["icon"]?.asString
        let item: ContextMenuItem = display.isEmpty && images == nil
            ? ContextMenuItem(shown, handler: handler, state: state, destructive: destructive, itemImage: icon, keyEquivalent: key, removeTail: removeTail, overrideWidth: width, titleSpans: titleSpans, locked: locked)
            : LoomMenuHostItem(shown, display: Dictionary(uniqueKeysWithValues: display.map { ($0.key, native($0.value, natives)) }), images: images, handler: handler, state: state, destructive: destructive, itemImage: icon, keyEquivalent: key, removeTail: removeTail, overrideWidth: width, titleSpans: titleSpans, locked: locked)
        if fields["slider"] != nil { (item as? LoomMenuHostItem)?.onSlide = { pick(.list([id, .string($0), $1.map(Value.double) ?? .null])) } }
        if let modifiers = returnKeyModifiers(shortcut) { (item.keyEquivalent, item.keyEquivalentModifierMask) = ("\r", .init(rawValue: modifiers.rawValue)) }
        if fields["full"]?.isTruthy == true { item.title = title }
        if fields["enabled"].map({ $0 != .null && !$0.isTruthy }) == true { item.isEnabled = false }
        if let children = fields["items"], let list = children.asList, !list.isEmpty {
            item.documentSubmenu = menu(items(children, natives: natives, images: images, custom: custom, pick: pick), betterInside: fields["betterInside"]?.isTruthy == true)
        }
        return item
    }

    static func native(_ value: Value, _ natives: [String: Any]) -> Any {
        guard !natives.isEmpty else { return value }
        switch value {
        case let .string(key): return natives[key] ?? value
        case let .record(fields): return fields.reduce(into: [String: Any]()) { if $1.value != .null { $0[$1.key] = native($1.value, natives) } }
        case let .list(list): return list.map { native($0, natives) }
        default: return value
        }
    }

    static let itemKeys: Set<String> = ["title", "id", "destructive", "icon", "key", "wrap", "tail", "subtitle", "checked", "enabled", "lock", "items", "separator", "custom", "full", "loadMore", "betterInside", "omitEmpty"]

    private static func runtime(_ id: String, bundle: Bundle) -> LoomRule? {
        let key = Key(id: id, bundle: ObjectIdentifier(bundle))
        #if !DEBUG
        if let runtime = readers[key] { return runtime }
        #endif
        guard let latest = try? LoomScreenSource.bundled(id: id, bundle: bundle).bundledDocument() else { return nil }
        if let runtime = readers[key], runtime.document == latest { return runtime }
        let runtime = LoomRule(document: latest, environment: LoomStrings.shared, trust: .app)
        readers[key] = runtime
        return runtime
    }

    private static func screen(_ id: String, bundle: Bundle, account: AnyObject?) -> LoomEmbeddedScreen? {
        let key = Key(id: id, bundle: ObjectIdentifier(bundle))
        if let screen = screens[key], screen.account === account { return screen }
        guard let environment = (account as? LoomUIContextProviding)?.loomUI ?? InputDataUIHooks.loomEnvironment(theme),
              let screen = LoomEmbeddedScreen(.bundled(id: id, bundle: bundle), environment: environment, account: account, frame: .zero, rendersInitially: false) else { return nil }
        screens[key]?.view.removeFromSuperview()
        screens[key] = screen
        return screen
    }

    private static func paletteContext(_ colors: ColorPalette) -> LoomUIContext? {
        if let palette, palette.colors == colors { return palette.context }
        guard let context = InputDataUIHooks.loomEnvironment(theme.withUpdatedColors(colors))?.context else { return nil }
        palette = (colors, context)
        return context
    }
}

protocol LoomMenuHostImages: AnyObject { var menuImages: LoomImageSource? { get } }

private final class LoomMenuHostItem: ContextMenuItem, LoomMenuHostImages {
    private let display: [String: Any]
    let menuImages: LoomImageSource?
    var onSlide: ((String, Double?) -> Void)?

    init(_ title: String, display: [String: Any], images: LoomImageSource?, handler: (() -> Void)?, state: ContextMenuItem.State?, destructive: Bool, itemImage: String?, keyEquivalent: ContextMenuItem.KeyEquiavalent, removeTail: Bool, overrideWidth: CGFloat?, titleSpans: Value?, locked: Bool) {
        (self.display, self.menuImages) = (display, images)
        super.init(title, handler: handler, state: state, destructive: destructive, itemImage: itemImage, keyEquivalent: keyEquivalent, removeTail: removeTail, overrideWidth: overrideWidth, titleSpans: titleSpans, locked: locked)
    }

    override var rowFields: [String: Any] { display }
    override func rowEvent(_ name: String, value: Any?) -> Bool {
        onSlide?(name, value as? Double ?? (value as? Int).map(Double.init))
        return false
    }
}

open class LoomMenuHostLiveItem: ContextMenuItem, LoomMenuHostImages {
    private let rows: (Value, String) -> Value
    private var display: [String: Any] = [:]
    let menuImages: LoomImageSource?
    public var onLoadMore: (() -> Void)?
    public var onFirstShow: (() -> Void)?
    private var shown = false

    public init(document: String, bundle: Bundle, images: LoomImageSource? = nil) {
        (self.rows, self.menuImages) = ({ LoomMenuHost.rows(document, bundle: bundle, data: $0, handler: $1) }, images)
        super.init("", handler: nil, removeTail: true)
    }

    @discardableResult
    public func update(_ data: Value, handler name: String = "menu", natives: [String: Any] = [:], custom: (LoomRecord) -> [ContextMenuItem] = { _ in [] }, pick: @escaping (Value) -> Void) -> LoomRecord {
        guard case let .record(fields) = rows(data, name).asList?.first ?? .null else { return LoomRecord() }
        setDisplay(fields, natives: natives)
        let title = fields["title"]?.text ?? "", id = fields["id"] ?? .null
        itemImage = fields["icon"]?.asString
        handler = id == .null ? nil : { pick(id) }
        state = fields["checked"]?.isTruthy == true ? .on : .off
        if let children = fields["items"]?.asList, !children.isEmpty {
            let menu = documentSubmenu ?? LoomMenuHost()
            menu.loadMore = fields["loadMore"]?.isTruthy == true ? { [weak self] in self?.onLoadMore?() } : nil
            menu.items = LoomMenuHost.items(.list(children), natives: natives, images: menuImages, custom: custom, pick: pick)
            if documentSubmenu !== menu { documentSubmenu = menu }
        } else if documentSubmenu != nil, fields["pending"]?.isTruthy != true {
            documentSubmenu = nil
        }
        if self.title != title { self.title = title } else { redraw() }
        return fields
    }

    private func setDisplay(_ fields: LoomRecord, natives: [String: Any]) {
        display = fields.filter { ($0.key == "wrap" || !LoomMenuHost.itemKeys.contains($0.key)) && $0.value != .null }.reduce(into: [:]) { $0[$1.key] = LoomMenuHost.native($1.value, natives) }
    }

    public override var rowFields: [String: Any] {
        if !shown { shown = true; onFirstShow?() }
        return display
    }
}
