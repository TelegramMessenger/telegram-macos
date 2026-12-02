import AppKit
import CoreText
import Localization
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramUtils
import TGUIKit

final class ChannelEventLogCaption {
    struct Link {
        let range: NSRange
        let value: Any
        let title: String
    }

    let source: NSAttributedString
    let interactions = LinkHooks.shared.globalLinkExecutor()
    private let shapedSource: NSAttributedString
    private let hitLinks: [(range: NSRange, target: String)]
    let links: [Link]
    private let lineLimit: Int
    private let alignment: NSTextAlignment
    private(set) var measuredWidth: CGFloat?
    private(set) var layout: LoomHostTextLayout?

    init(_ source: NSAttributedString, lineLimit: Int = 0, alignment: NSTextAlignment = .left) {
        self.source = NSAttributedString(attributedString: source)
        self.lineLimit = lineLimit
        self.alignment = alignment
        let shaped = NSMutableAttributedString(attributedString: source)
        var hitLinks: [(range: NSRange, target: String)] = []
        var links: [Link] = []
        source.enumerateAttribute(.link, in: NSRange(location: 0, length: source.length)) { value, range, _ in
            guard let value else { return }
            let target = String(links.count)
            let title = TGUIKitAccessibility.trimmingTrailingChevron(source.attributedSubstring(from: range).string)
            links.append(Link(range: range, value: value, title: title))
            shaped.addAttribute(.link, value: target, range: range)
            source.enumerateAttributes(in: range) { _, hitRange, _ in
                hitLinks.append((hitRange, target))
            }
        }
        self.shapedSource = NSAttributedString(attributedString: shaped)
        self.hitLinks = hitLinks
        self.links = links
    }

    var layoutSize: CGSize { layout?.size ?? .zero }

    func measure(width: CGFloat) {
        guard measuredWidth != width else { return }
        measuredWidth = width
        guard let shape = TextSystem.shapeAttributedText(shapedSource, maxWidth: width, alignment: alignment == .center ? .center : .natural,
                                                         lineLimit: lineLimit == 0 ? nil : lineLimit) else {
            layout = nil
            return
        }
        layout = LoomHostTextLayout(lines: shape.lines, origins: shape.origins, size: shape.size, lineHeight: shape.lineHeight,
                                    string: shapedSource, paletteIdentity: 0, supported: true, links: hitLinks)
    }

    func linkValue(_ target: String) -> Any? {
        guard let index = Int(target), links.indices.contains(index) else { return nil }
        return links[index].value
    }

    func compactLayout() -> TextViewLayout {
        let drawable = NSMutableAttributedString(attributedString: source)
        drawable.removeAttribute(.cursor, range: NSRange(location: 0, length: drawable.length))
        let layout = TextViewLayout(drawable, maximumNumberOfLines: Int32(lineLimit), alignment: alignment)
        layout.interactions = interactions
        return layout
    }
}

final class ChannelEventLogCaptionView: View {
    private static let inkInset = CGSize(width: 2, height: 3)
    private static let document = Document(
        state: [StateSlot(name: "spans", initial: .list([])), StateSlot(name: "selectable", initial: .bool(false)),
                StateSlot(name: "smooth", initial: .bool(false))],
        exprs: [Expr(code: [.slot(0)]), Expr(code: [.slot(1)]), Expr(code: [.slot(2)]), Expr(code: [.local(0)])],
        actions: [Action(ops: [.emit(name: "openLink", args: [3])])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)), Prop(.selectable, .expr(1)), Prop(.smoothFonts, .expr(2)), Prop(.onLink, .action(0)),
            Prop(.paddingH, .constant(.double(inkInset.width))), Prop(.paddingV, .constant(.double(inkInset.height))),
            Prop(.accessibilityRole, .constant(.string("none"))), Prop(.id, .constant(.string("caption")))
        ])],
        meta: LoomRecord(["background": .string("clear"), "structuralAnimation": .int(0)])
    )

    private let registry = LoomHostText(limit: 1)
    private let loom: LoomView
    private let allowsSelection: Bool
    private let menuRequest = MetaDisposable()
    private let hoverRequest = MetaDisposable()
    private var hoverTimer: SwiftSignalKit.Timer?
    private var hoveredLink: String?
    private var tracking: NSTrackingArea?
    fileprivate private(set) var caption: ChannelEventLogCaption?
    private var accessibilityLinks: [ChannelEventLogCaptionLink] = []
    private var measuredWidth: CGFloat?
    private var captionPresentation = presentation
    var moderationItems: () -> [ContextMenuItem] = { [] }

    init(selectable: Bool = false) {
        self.allowsSelection = selectable
        let libraries = LoomLibraries([])
        var context = LoomUIContext(theme: Self.captionTheme(captionPresentation), localize: { $0 })
        context.libraries = libraries
        loom = LoomView(document: Self.document, context: context, frame: .zero, trust: .app, rendersInitially: false, hostTextRegistry: registry)
        super.init(frame: .zero)
        layer?.masksToBounds = false
        if #available(macOS 14.0, *) { clipsToBounds = false }
        addSubview(loom)
        loom.backgroundToken = "clear"
        loom.acceptsFocus = selectable
        loom.preservesTextSelectionOnThemeChange = true
        loom.runtime.set("selectable", .bool(selectable))
        libraries.linkValue = { [weak self] in self?.caption?.linkValue($0) }
        loom.onEmit = { [weak self] action, values in
            guard action == "openLink", let caption = self?.caption, let target = values.first?.text, let link = caption.linkValue(target) else { return }
            caption.interactions.processURL(link)
        }
        loom.originalTextForCopy = { [weak self] _ in self?.caption?.source }
        loom.copyAttributedText = { [weak self] text in
            guard let interactions = self?.caption?.interactions else { return false }
            return interactions.copy?() == true || interactions.copyAttributedString(text)
        }
        loom.selectionOnlyTextMenu = { _ in !selectable }
        loom.textMenu = { [weak self] _, request in self?.showMenu(request) }
        loom.pointerCursor = { [weak self] point in self?.cursor(at: point) }
    }

    required convenience init(frame: NSRect) {
        self.init()
        self.frame = frame
    }

    deinit {
        menuRequest.dispose()
        hoverTimer?.invalidate()
        hoverRequest.dispose()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setCaption(_ caption: ChannelEventLogCaption?) {
        let currentPresentation = presentation
        if captionPresentation !== currentPresentation {
            captionPresentation = currentPresentation
            loom.theme = Self.captionTheme(currentPresentation)
        }
        if self.caption !== caption {
            let retainedSelection = self.caption?.source.string == caption?.source.string ? loom.selectedTextRange : nil
            menuRequest.set(nil)
            endLinkHover()
            loom.clearTextSelection()
            self.caption = caption
            accessibilityLinks = caption.map { caption in
                caption.links.compactMap { link in
                    link.title.isEmpty ? nil : ChannelEventLogCaptionLink(view: self, caption: caption, link: link)
                }
            } ?? []
            loom.nativeParagraphAttributedText = caption?.source
            measuredWidth = nil
            refreshCaption(force: true, selection: retainedSelection)
        } else {
            refreshCaption()
        }
    }

    func refreshCaption() {
        refreshCaption(force: false, selection: loom.selectedTextRange)
    }

    private func refreshCaption(force: Bool, selection: NSRange?) {
        guard force || measuredWidth != caption?.measuredWidth else { return }
        measuredWidth = caption?.measuredWidth
        let spans: Value
        if let caption, let layout = caption.layout {
            let generation = registry.register("caption", layout.withFixedColors())
            spans = .list([.record(["text": .string(caption.source.string), "host": .string("caption"), "gen": .int(Int(generation))])])
        } else {
            registry.unregister("caption")
            spans = .list([])
        }
        loom.performPresentationUpdate {
            setFrameSize(caption?.layoutSize ?? .zero)
            loom.frame = bounds.isEmpty ? .zero : bounds.insetBy(dx: -Self.inkInset.width, dy: -Self.inkInset.height)
            loom.runtime.set("spans", spans)
            loom.updateNow()
        }
        if let selection, let element = loom.element(id: "caption"),
           let caption, caption.layout != nil, NSMaxRange(selection) <= caption.source.length {
            loom.setTextSelection(element, selection)
        }
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !TGUIKitAccessibility.isVisuallyHidden(self) && accessibilityValue() != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }

    override func accessibilityValue() -> Any? {
        guard let caption else { return nil }
        let spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(caption.source))
        return spoken.isEmpty ? nil : spoken
    }

    override func accessibilityChildren() -> [Any]? {
        TGUIKitAccessibility.isEnabled ? accessibilityLinks : super.accessibilityChildren()
    }

    private static func captionTheme(_ presentation: PresentationTheme) -> LoomTheme {
        var theme = LoomTheme.light
        theme.colors["selection"] = presentation.colors.selectText.cgColor
        let filter = presentation.contentFilter
        theme.hostTextContentFilter = filter.isIdentity ? nil : LoomHostTextContentFilter(id: filter, applyBGRA: filter.applyBGRA)
        return theme
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            menuRequest.set(nil)
            endLinkHover()
        }
        updateFontSmoothing()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateFontSmoothing()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseExited(with event: NSEvent) {
        endLinkHover()
        super.mouseExited(with: event)
    }

    private func cursor(at point: CGPoint) -> NSCursor? {
        guard visibleRect.contains(convert(point, from: loom)), let caption,
              let target = loom.nativeParagraphLink(at: point)?.target, let link = caption.linkValue(target) else {
            endLinkHover()
            return allowsSelection ? .iBeam : .arrow
        }
        caption.interactions.hoverOnLink(.entered(link))
        guard hoveredLink != target else { return .pointingHand }
        changeHover(to: target)
        if let preview = caption.interactions.longHoverOnLink {
            let timer = SwiftSignalKit.Timer(timeout: 1, repeat: false, completion: { [weak self, weak caption] timer in
                guard let self, let caption, self.caption === caption, hoverTimer === timer, hoveredLink == target else { return }
                if contextMenuOnScreen() {
                    endLinkHover()
                } else {
                    hoverTimer = nil
                    let request = preview(link, self)
                    if self.caption === caption, hoveredLink == target { hoverRequest.set(request) } else { request?.dispose() }
                }
            }, queue: .mainQueue())
            hoverTimer = timer
            timer.start()
        }
        return .pointingHand
    }

    private func endLinkHover() {
        guard hoveredLink != nil else { return }
        changeHover(to: nil)
        caption?.interactions.hoverOnLink(.exited)
    }

    private func changeHover(to target: String?) {
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoverRequest.set(nil)
        hoveredLink = target
    }

    private func updateFontSmoothing() {
        let smooth = Value.bool((window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1) == 1)
        guard loom.runtime.value(of: "smooth") != smooth else { return }
        loom.runtime.set("smooth", smooth)
        loom.updateNow()
    }

    private func showMenu(_ request: LoomTextMenu) {
        guard let caption, let window = window as? Window else { return }
        let interactions = caption.interactions
        let moderation = moderationItems()
        let resolved = request.linkValue.flatMap(interactions.resolveLink)
        let title = request.linkValue.flatMap { link in
            guard moderation.isEmpty || resolved != nil else { return Optional<String>.none }
            return interactions.localizeLinkCopy(interactions.makeLinkType((link, request.linkText ?? "")))
        } ?? localizedString("Text.Copy")
        let selection = request.attributedText ?? (moderation.isEmpty ? nil : caption.source)
        let translationText = request.attributedText?.string ?? caption.source.string
        let menu = ContextMenu()
        menu.addItem(ContextMenuItem(title, handler: {
            if let resolved {
                copyToClipboard(resolved)
            } else if let selection, interactions.copy?() != true, !interactions.copyAttributedString(selection) {
                copyToClipboard(selection.string)
            }
        }, itemImage: TextView.context_copy_animation))
        if resolved == nil, let translate = interactions.translate?(translationText, window) {
            menu.addItem(translate)
        }
        if !moderation.isEmpty {
            menu.addItem(ContextSeparatorItem())
            moderation.forEach(menu.addItem)
        }
        let topWindow = interactions.topWindow?() ?? .single(nil)
        menuRequest.set((topWindow |> deliverOnMainQueue |> take(1)).start(next: { [weak self, weak caption] topWindow in
            guard let self, let caption, self.caption === caption, self.window === window else { return }
            menu.topWindow = topWindow
            AppMenu.show(menu: menu, event: request.event, for: self)
        }))
    }
}

private final class ChannelEventLogCaptionLink: NSAccessibilityElement {
    private weak var view: ChannelEventLogCaptionView?
    private weak var caption: ChannelEventLogCaption?
    private let link: ChannelEventLogCaption.Link

    init(view: ChannelEventLogCaptionView, caption: ChannelEventLogCaption, link: ChannelEventLogCaption.Link) {
        self.view = view
        self.caption = caption
        self.link = link
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .link }
    override func accessibilityLabel() -> String? { link.title }
    override func accessibilityParent() -> Any? { view }

    override func accessibilityFrame() -> NSRect {
        guard let view, let layout = caption?.layout else { return .zero }
        var bounds = CGRect.null
        for (line, origin) in zip(layout.lines, layout.origins) {
            let range = CTLineGetStringRange(line)
            let visible = NSIntersectionRange(link.range, NSRange(location: range.location, length: range.length))
            guard visible.length > 0 else { continue }
            let start = CTLineGetOffsetForStringIndex(line, visible.location, nil)
            let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(visible), nil)
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(line, nil, &descent, &leading)
            let height = layout.lineHeight + ceil(descent - leading)
            let rect = CGRect(x: origin.x + min(start, end), y: origin.y + 2 - layout.lineHeight,
                              width: abs(end - start), height: height)
            bounds = bounds.union(rect)
        }
        return bounds.isNull ? .zero : NSAccessibility.screenRect(fromView: view, rect: bounds)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let view, let caption, view.caption === caption else { return false }
        caption.interactions.processURL(link.value)
        return true
    }
}
