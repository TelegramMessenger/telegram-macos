import Cocoa
import LoomNative
import TelegramTheme
import LoomCore
import LoomUI
import LoomTelegram

private weak var shownLoomMenu: ContextMenu?
private var shownMenuPresenter: LoomMenuPresenter?

public struct LoomMenuOptions {
    public var event: NSEvent?
    public var topPanel: LoomMenuPresenter.TopPanel?
    public var bottomAnchor: Bool
    public var blocksParentInput = false
    public weak var anchor: NSView?
    public var betterInside: Bool
    public var onShow: (() -> Void)?
    public var onClose: (() -> Void)?
    public var announceAccessibility: ((LoomView) -> Void)?
    public var context: LoomUIContext?
    public var style: LoomMenuPresenter.Style?
    public var images: LoomImageSource?
    public var layers: LoomHostedLayerFactory?

    public init(event: NSEvent? = nil, topPanel: LoomMenuPresenter.TopPanel? = nil, bottomAnchor: Bool = false, anchor: NSView? = nil, betterInside: Bool = false) {
        self.event = event
        self.topPanel = topPanel
        self.bottomAnchor = bottomAnchor
        self.anchor = anchor
        self.betterInside = betterInside
    }

    public init(_ menu: ContextMenu, event: NSEvent?, anchor: NSView? = nil) {
        self.init(event: event, topPanel: menu.topWindow.flatMap(LoomMenuOptions.topPanel), bottomAnchor: menu.bottomAnchor, anchor: anchor, betterInside: menu.betterInside)
        self.onShow = { menu.onShow(menu) }
        self.onClose = { menu.onClose() }
    }

    static func topPanel(_ window: Window) -> LoomMenuPresenter.TopPanel? {
        guard let view = window.contentView?.subviews.first else { return nil }
        let accessory = view as? AppMenuCursorAppearance
        let cursor = accessory.flatMap { $0.canAppearFromCursor ? $0 : nil }
        return LoomMenuPresenter.TopPanel(view: view, size: window.frame.size, extra: cursor != nil ? AppMenuCursorAppearanceExtraHeight : 0, appear: cursor.map { cursor in { cursor.appearFromCursor($0) } })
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
    private let icon: (ContextMenuItem) -> String?
    private let spans: (NSAttributedString) -> Value
    private let custom: ((ContextMenuItem) -> [String: Value]?)?
    public private(set) var rejection: String?

    public init(icon: @escaping (ContextMenuItem) -> String?, spans: @escaping (NSAttributedString) -> Value, custom: ((ContextMenuItem) -> [String: Value]?)? = nil) {
        self.icon = icon
        self.spans = spans
        self.custom = custom
    }

    public static func spans(_ attributed: NSAttributedString, emoji: (Any) -> String?) -> Value {
        var out: [Value] = []
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, range, _ in
            var span: [String: Value] = ["text": .string(attributed.attributedSubstring(from: range).string)]
            if let item = attributes[TextInputAttributes.embedded], let id = emoji(item) {
                span["emoji"] = .string(id)
            }
            if let color = attributes[.foregroundColor] as? NSColor {
                span["color"] = .string(hex(color))
            }
            if let font = attributes[.font] as? NSFont, let weight = weight(font) {
                span["weight"] = .string(weight)
            }
            out.append(.record(span))
        }
        return .list(Array(out.prefix(LoomSpans.maxSpans)))
    }

    public static func weight(_ font: NSFont) -> String? {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        guard let raw = traits?[.weight] as? CGFloat else { return nil }
        if raw >= NSFont.Weight.bold.rawValue - 0.01 { return "bold" }
        if raw >= NSFont.Weight.semibold.rawValue - 0.01 { return "semibold" }
        if raw >= NSFont.Weight.medium.rawValue - 0.01 { return "medium" }
        return nil
    }

    public static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        func byte(_ v: CGFloat) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x%02x", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent), byte(c.alphaComponent))
    }

    public func records(_ items: [ContextMenuItem]) -> Value? {
        var handlers: [() -> Void] = []
        var hovers: [Int: () -> Void] = [:]
        var rejection: String?
        func reject(_ item: ContextMenuItem, _ reason: String) -> [Value]? {
            rejection = "\(item.title): \(reason)"
            return nil
        }
        func convert(_ items: [ContextMenuItem]) -> [Value]? {
            var out: [Value] = []
            for item in items {
                if type(of: item) == ContextSeparatorItem.self {
                    out.append(.record(["separator": .bool(true)]))
                    continue
                }
                if type(of: item) != ContextMenuItem.self {
                    guard var record = custom?(item) else { return reject(item, "\(type(of: item))") }
                    let id = handlers.count
                    record["id"] = .int(id)
                    handlers.append(item.handler ?? {})
                    out.append(.record(LoomRecord(record)))
                    continue
                }
                if item.locked { return reject(item, "locked") }
                if item.image != nil { return reject(item, "image") }
                if item.stateOnImage != nil { return reject(item, "stateOnImage") }
                if !item.removeTail, item.overrideWidth == nil { return reject(item, "removeTail without overrideWidth") }
                var record: [String: Value] = [
                    "title": .string(item.richTitle?.string ?? item.title),
                    "destructive": .bool(item.itemMode == .destruct),
                    "checked": .bool(item.state == .on),
                ]
                if item.itemImage != nil {
                    guard let name = icon(item) else { return reject(item, "itemImage \(item.itemImage.map { String(describing: type(of: $0(.black, item))) } ?? "")") }
                    record["icon"] = .string(name)
                }
                if let attributed = item.richTitle {
                    record["spans"] = spans(attributed)
                }
                if !item.isEnabled {
                    record["enabled"] = .bool(false)
                }
                if item.keyEquivalentValue != .none {
                    record["key"] = .string(item.keyEquivalentValue.rawValue)
                }
                if !item.removeTail, let width = item.overrideWidth {
                    record["wrap"] = .int(Int(width))
                }
                if let submenu = item.submenu as? ContextMenu {
                    guard let children = convert(submenu.contextItems) else { return nil }
                    record["items"] = .list(children)
                } else if let submenu = item.submenu {
                    return reject(item, "submenu \(type(of: submenu))")
                } else {
                    let id = handlers.count
                    record["id"] = .int(id)
                    handlers.append(item.handler ?? {})
                    if let hover = item.hover {
                        record["hover"] = .bool(true)
                        hovers[id] = hover
                    }
                }
                out.append(.record(record))
            }
            return out
        }
        let list = convert(items)
        self.rejection = rejection
        guard let list else { return nil }
        self.handlers = handlers
        self.hovers = hovers
        return .list(list)
    }

    public func pick(_ id: Value) {
        guard let index = id.asInt, index >= 0, index < handlers.count else { return }
        let handler = handlers[index]
        handlers = []
        hovers = [:]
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
    public static var document: Document? { try? source.developmentDocument() }
    #else
    public static let document: Document? = try? LoomScreenSource.bundled(id: "ui.menu", bundle: .module).bundledDocument()
    #endif

    public static func entries(_ items: [LoomMenuItem], hasIcon: (String) -> Bool) -> (entries: [LoomMenuEntry], leaves: [LoomMenuItem]) {
        var leaves: [LoomMenuItem] = []
        func entry(_ item: LoomMenuItem) -> LoomMenuEntry {
            let submenu = item.submenu.map(entry)
            let pick = item.separator || !submenu.isEmpty ? -1 : leaves.count
            if pick >= 0 { leaves.append(item) }
            let icon = item.icon.flatMap { hasIcon($0) ? $0 : nil } ?? ""
            var fields: [String: Value] = [
                "title": .string(item.title),
                "lottie": .string(icon),
                "checked": .bool(item.checked),
                "destructive": .bool(item.destructive),
                "separator": .bool(item.separator),
                "items": .list(submenu.map { $0.data }),
                "pick": .int(pick),
            ]
            if item.spans != .null { fields["spans"] = item.spans }
            if !item.enabled { fields["enabled"] = .bool(false) }
            if !item.key.isEmpty { fields["key"] = .string(item.key) }
            if item.wrap > 0 { fields["wrap"] = .int(item.wrap) }
            if !item.image.isEmpty { fields["image"] = .string(item.image) }
            if item.nameMark != .null { fields["nameMark"] = item.nameMark }
            if item.badgeSpace {
                fields["badge"] = .string(item.badge)
                fields["badgeSpace"] = .bool(true)
            }
            if !item.avatar.isEmpty {
                fields["avatar"] = .string(item.avatar)
                fields["status"] = .string(item.status)
                fields["ring"] = .bool(item.ring)
                fields["lock"] = .bool(item.lock)
            }
            return LoomMenuEntry(title: item.title, enabled: item.enabled, separator: item.separator, key: item.key, submenu: submenu, data: .record(LoomRecord(fields)), hovers: item.hovers && pick >= 0)
        }
        let entries = items.map(entry)
        return (entries, leaves)
    }

    public static func style() -> LoomMenuPresenter.Style {
        style(AppMenu.Presentation.current(theme.colors))
    }

    public static func style(_ presentation: AppMenu.Presentation) -> LoomMenuPresenter.Style {
        let glass = System.liquidGlass, blur = System.blurEnabled
        let fill = presentation.backdropColor(nativeGlass: glass, blur: blur)
        return LoomMenuPresenter.Style(backdrop: glass ? .glass : blur ? .blur : .veil, dark: presentation.colors.isDark, fill: fill.cgColor)
    }
}

public extension LoomView {
    private var menuPresentation: (event: NSEvent, view: NSView)? {
        guard let window = window else { return nil }
        if let anchor = menuAnchor {
            return (anchor.event, anchor.view)
        }
        if let pending = pendingMenu, pending.view === self, let event = pending.options.event, event.window === window {
            if let anchor = pending.options.anchor, anchor.window === window {
                return (event, anchor)
            }
            return (event, self)
        }
        if let menuEvent = menuEvent {
            return (menuEvent, self)
        }
        if let pressTapEvent {
            return (pressTapEvent, self)
        }
        if let current = NSApp.currentEvent, current.window === window, current.type == .leftMouseDown || current.type == .rightMouseDown {
            return (current, self)
        }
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

    func showMenu(_ items: [ContextMenuItem], event: NSEvent? = nil) {
        guard !items.isEmpty, !menuIsShown, let presentation = event.map({ ($0, self as NSView) }) ?? menuPresentation else { return }
        let menu = ContextMenu()
        for item in items {
            menu.addItem(item)
        }
        shownLoomMenu = menu
        AppMenu.show(menu: menu, event: presentation.event, for: presentation.view)
    }

    private func findPopUpAnchor(in element: Element) -> Element? {
        for (index, child) in element.children.enumerated() {
            if child.kind == .image, child.style.image == "icon.settingsPopUp" {
                if index > 0, element.children[index - 1].kind == .text, !element.children[index - 1].style.text.isEmpty {
                    return element.children[index - 1]
                }
                return child
            }
            if let found = findPopUpAnchor(in: child) { return found }
        }
        return nil
    }

    private func popUpMenuMetrics(entries: [LoomMenuEntry], screenHeight: CGFloat) -> (index: Int, rowCenterY: CGFloat, textInset: CGFloat) {
        let purified = LoomMenuEntry.purify(entries)
        let checkedIndex = purified.firstIndex(where: {
            if case let .record(fields) = $0.data { return fields["checked"]?.isTruthy == true }
            return false
        }) ?? 0
        var blockStart = checkedIndex
        while blockStart > 0 && !purified[blockStart - 1].separator { blockStart -= 1 }
        var blockEnd = checkedIndex
        while blockEnd + 1 < purified.count && !purified[blockEnd + 1].separator { blockEnd += 1 }
        var hasIcons = false
        for i in blockStart ... blockEnd where i < purified.count {
            if case let .record(fields) = purified[i].data {
                if !(fields["lottie"]?.text ?? "").isEmpty || !(fields["image"]?.text ?? "").isEmpty || fields["drawable"] != nil {
                    hasIcons = true
                    break
                }
            }
        }
        var y: CGFloat = 5
        for i in 0 ..< min(checkedIndex, purified.count) {
            y += purified[i].separator ? 5 : 28
        }
        let limit = min(LoomMenuLayout.clickMaxHeight, max(100, screenHeight - 200))
        let rowCenterY = min(y + 14, max(19, limit - 19))
        return (checkedIndex, rowCenterY, hasIcons ? 38 : 14)
    }

    @discardableResult
    func showMenu(_ items: [LoomMenuItem], context: LoomUIContext, media: LoomNativeControlFactory?, hasIcon: (String) -> Bool, event: NSEvent? = nil, hover: ((LoomMenuItem) -> Void)? = nil, pick: @escaping (LoomMenuItem) -> Void) -> LoomMenuPresenter? {
        guard !items.isEmpty, !menuIsShown, let presentation = event.map({ ($0, self as NSView) }) ?? menuPresentation, let document = LoomMenuDocument.document else { return nil }
        let (entries, leaves) = LoomMenuDocument.entries(items, hasIcon: hasIcon)
        let options = pendingMenu.flatMap { $0.view === self ? $0.options : nil }
        let context = options?.context ?? context
        let images = options?.images
        #if DEBUG
        var currentDocument = document
        #endif
        let presenter = LoomMenuPresenter(entries: entries, style: options?.style ?? LoomMenuDocument.style()) { items in
            #if DEBUG
            let document = currentDocument
            #endif
            return LoomView(document: document, context: context, initialState: ["items": items], images: images, media: media, layers: options?.layers, trust: .app)
        }
        #if DEBUG
        presenter.liveDocument = LoomMenuDocument.source.observeDevelopment { [weak presenter] document in
            guard currentDocument != document else { return }
            currentDocument = document
            presenter?.reloadDocument(document, context: context)
        }
        #endif
        if let options {
            presenter.topPanel = options.topPanel
            presenter.bottomAnchor = options.bottomAnchor
            presenter.blocksParentInput = options.blocksParentInput
            presenter.announceAccessibility = options.announceAccessibility
            presenter.betterInside = options.betterInside
        }
        var popUpPlacement: (anchor: NSRect, index: Int, textInset: CGFloat)?
        var showEvent = presentation.event
        if event == nil, menuEvent == nil, let window = self.window, let active = activeElement, let anchorElement = findPopUpAnchor(in: active) {
            let localRect = self.rect(of: anchorElement)
            if localRect.width > 0, localRect.height > 0 {
                let popUpAnchor = window.convertToScreen(convert(localRect, to: nil))
                let screenHeight = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
                let metrics = popUpMenuMetrics(entries: entries, screenHeight: screenHeight)
                let triggerScreen = NSPoint(x: popUpAnchor.minX - 2 - metrics.textInset, y: popUpAnchor.midY + metrics.rowCenterY)
                let triggerWindow = window.convertPoint(fromScreen: triggerScreen)
                let mouseType: NSEvent.EventType = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp].contains(presentation.event.type) ? presentation.event.type : .leftMouseDown
                if let synthetic = NSEvent.mouseEvent(with: mouseType, location: triggerWindow, modifierFlags: presentation.event.modifierFlags, timestamp: presentation.event.timestamp, windowNumber: window.windowNumber, context: nil, eventNumber: presentation.event.eventNumber, clickCount: 1, pressure: 1) {
                    showEvent = synthetic
                }
                popUpPlacement = (popUpAnchor, metrics.index, metrics.textInset)
            }
        }
        weak var rootContent: LoomView?
        presenter.onLevel = { content, _ in
            if rootContent == nil { rootContent = content }
        }
        let anchor = presentation.view
        let shown = options?.onShow
        let closed = options?.onClose
        presenter.onShow = { [weak anchor] in
            (anchor as? Control)?.isSelected = true
            shown?()
        }
        presenter.onClose = { [weak anchor, weak presenter] in
            (anchor as? Control)?.isSelected = false
            closed?()
            DispatchQueue.main.async {
                if let anchor { ModalMorphContextSource.clearOwner(anchor) }
                if shownMenuPresenter === presenter { shownMenuPresenter = nil }
            }
        }
        presenter.onPick = { [weak presenter] _ in
            guard let picked = presenter?.pickedRow, case let .record(fields) = picked.entry.data, let index = fields["pick"]?.asInt, index >= 0, index < leaves.count else { return }
            if let window = picked.content.window, let image = ModalMorphTransition.controlImage(picked.content, rect: picked.rect) {
                ModalMorphContextSource.register(image: image, screenRect: window.convertToScreen(picked.content.convert(picked.rect, to: nil)))
            }
            pick(leaves[index])
        }
        if let hover {
            presenter.onHover = { _, entry in
                guard case let .record(fields) = entry.data, let index = fields["pick"]?.asInt, index >= 0, index < leaves.count else { return }
                hover(leaves[index])
            }
        }
        NSCursor.arrow.set()
        ModalMorphContextSource.registerOwner(anchor)
        shownMenuPresenter = presenter
        presenter.routeKeyboardThroughParent(showEvent.window ?? anchor.window)
        presenter.show(event: showEvent, from: anchor)
        if presenter.windows.isEmpty {
            shownMenuPresenter = nil
            ModalMorphContextSource.clearOwner(anchor)
            return nil
        }
        if let placement = popUpPlacement, let menuWindow = presenter.windows.first, let content = rootContent, let rowElement = content.element(id: "menu.\(placement.index)"), let ownerWindow = self.window {
            let rowRect = menuWindow.convertToScreen(content.convert(content.rect(of: rowElement), to: nil))
            var frame = menuWindow.frame
            frame.origin.x += placement.anchor.minX - (rowRect.minX + placement.textInset)
            frame.origin.y += placement.anchor.midY - rowRect.midY
            let visible = (options?.betterInside == true || ownerWindow.styleMask.contains(.fullScreen)) ? ownerWindow.frame : (ownerWindow.screen?.visibleFrame ?? frame)
            if frame.maxX > visible.maxX { frame.origin.x = visible.maxX - frame.width }
            if frame.minX < visible.minX { frame.origin.x = visible.minX }
            if frame.minY < visible.minY { frame.origin.y = visible.minY }
            if frame.maxY > visible.maxY { frame.origin.y = visible.maxY - frame.height }
            if abs(frame.origin.x - menuWindow.frame.origin.x) > 0.5 || abs(frame.origin.y - menuWindow.frame.origin.y) > 0.5 {
                menuWindow.setFrameOrigin(frame.origin)
            }
        }
        return presenter
    }
}

public extension LoomScreenController {
    func showMenu(_ items: [ContextMenuItem]) {
        loomView?.showMenu(items)
    }
}
