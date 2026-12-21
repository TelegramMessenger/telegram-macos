import Cocoa
import CoreText
import InlineStickerLayer
import InputDataUI
import InputTextView
import InstantPageRendering
import LoomCore
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils
import LoomUI
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

let articleEnvironment = LoomUIEnvironment {
    var palette = LoomTheme.light
    palette.images = { name in
        switch name {
        case "articleCheck": return TelegramThemeHooks.shared.image(.iconPollSelected).precomposed()
        case "Icon_Quote", "Icon_CopyCode", "Icon_RichText_QuoteOpen", "Icon_RichText_QuoteClose":
            return TelegramVectorIcons.named(name)?.precomposed()
        case "articleAction.url": return instantPageButtonActionIcon(.url)
        case "articleAction.share": return instantPageButtonActionIcon(.share)
        case "articleAction.profile": return instantPageButtonActionIcon(.profile)
        case "articleAction.web": return instantPageButtonActionIcon(.web)
        case "articleAction.copy": return instantPageButtonActionIcon(.copy)
        case "articleAction.payment": return instantPageButtonActionIcon(.payment)
        case "articleUnsupportedBackground": return TelegramThemeHooks.shared.image(.iconUnsupportedBackground).precomposed()
        case "articleUnsupportedForeground": return TelegramThemeHooks.shared.image(.iconUnsupportedForeground).precomposed()
        default: return nil
        }
    }
    return LoomUIContext(theme: palette, localize: { localizedString($0) })
}

private final class ArticleFormulaImages: LoomImageSource {
    private var images: [String: NSImage] = [:]

    func add(_ image: NSImage) -> String {
        let source = "articleFormula:\(ObjectIdentifier(image))"
        images[source] = image
        return source
    }

    func removeAll() { images.removeAll() }

    func handles(_ name: String) -> Bool { name.hasPrefix("articleFormula:") }

    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name]?.cgImage(forProposedRect: nil, context: nil, hints: nil), false)
        return nil
    }
}

final class ArticleAttachment<Content>: LoomNativeControl {
    let view: NSView
    let content: Content
    let followsAncestorMotion: Bool
    private let apply: (Content, Element) -> Void
    private let clean: (Content) -> Void

    init(_ view: NSView, _ content: Content, followsAncestorMotion: Bool = false, apply: @escaping (Content, Element) -> Void = { _, _ in }, clean: @escaping (Content) -> Void = { _ in }) {
        self.view = view
        self.content = content
        self.followsAncestorMotion = followsAncestorMotion
        self.apply = apply
        self.clean = clean
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) { apply(content, element) }

    deinit { clean(content) }
}

private final class ArticleDust: LoomHostedLayer {
    private let particles = SpoilerDust.make()
    private let color: CGColor

    init(color: CGColor) {
        self.color = color
        setPlayable(false)
    }

    var layer: CALayer { particles }
    var playsMedia: Bool { true }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        SpoilerDust.update(particles, rect: CGRect(origin: .zero, size: size), color: color)
    }

    func setPlayable(_ playable: Bool) { SpoilerDust.freeze(layer, !playable) }
}

public final class ArticlePreview {
    static let emojiPrefix = "articleEmoji:"
    private static let dustPrefix = "articleInk:"

    public var mediaContentConfig: ArticleSlides.Configuration?
    public var openUrl: ((InstantPageUrlItem, _ confirm: Bool) -> Void)?
    public var buttonTapped: ((InstantPageButton) -> Void)?
    public var unsupportedTapped: (() -> Void)?

    public var canCopy = true {
        didSet { set("canCopy", .bool(canCopy)) }
    }

    public var context: (any AccountContextProtocol)? {
        didSet {
            guard context !== oldValue else { return }
            emojiSession &+= 1
            set("emojiSession", .int(context == nil ? 0 : emojiSession))
            if let current { publishHosted(current.layout, theme: current.theme) }
        }
    }

    public var view: LoomView { screen.view }

    private var screen: LoomEmbeddedScreen!
    private let formulas = ArticleFormulaImages()
    private let registry = LoomHostText(keepsTextForRegistration: true)
    private var current: (layout: InstantPageV2Layout, theme: InstantPageTheme)?
    private var emojiSession = 0
    private var emoji: [String: ArticleEmojiInk] = [:]
    private var texts: [String: InstantPageTextItem] = [:]
    private var links: [String: InstantPageUrlItem] = [:]
    private var buttons: [String: InstantPageInlineButtonAttachment] = [:]
    private var paragraphs: [String: (selection: [CGRect], concealed: Bool, value: Value)] = [:]
    private(set) var bodies: [Int: ArticlePreview] = [:]
    private var pressEvent: NSEvent?
    private var forwards = false
    private var isSection = false
    private var replaysPress = false
    private var highlights: [InstantPageCodeHighlight] = [] {
        didSet {
            let kept = Set(highlights.map(ObjectIdentifier.init))
            for highlight in oldValue where !kept.contains(ObjectIdentifier(highlight)) { highlight.removeObserver(owner: self) }
        }
    }
    private var highlightRefreshPending = false
    private var highlightObserver: NSObjectProtocol?

    public init?() {
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "chat.article.preview", bundle: .module), environment: articleEnvironment, account: nil, frame: .zero, images: formulas,
            media: { [weak self] element, _ in self?.hosted(element) }, layers: { [weak self] element in self?.layer(element.style.image) },
            automaticallyUpdatesAppearance: false, rendersInitially: false, hostTextRegistry: registry
        ) else { return nil }
        self.screen = screen
        let view = screen.view
        view.nativesFollowPaintOrder = true
        view.tracksPointerInActiveApp = true
        view.hostedLayerFilter = { $0.style.image.hasPrefix(Self.emojiPrefix) || $0.style.image.hasPrefix(Self.dustPrefix) }
        view.onHostPrimaryPointer = { [weak self] event, point in self?.route(event, at: point) ?? false }
        view.onHostScrollWheel = { [weak self] event in self?.scroll(event) ?? false }
        view.horizontalScrollClaim = { [weak self] point in
            guard let self else { return false }
            let local = self.view.convert(point, from: nil)
            self.view.runtime.handle("wheelProbe", [.double(local.x), .double(local.y)])
            return self.isTrue("wheelTaken")
        }
        view.onWindowChange = { [weak self] change in
            switch change {
            case let .attachment(window):
                self?.set("thinkingAttached", .bool(window != nil))
                self?.publishScale(window)
            case let .backingProperties(window):
                self?.publishScale(window)
            }
        }
        screen.onEvent = { [weak self] in self?.perform($0, $1) }
        highlightObserver = NotificationCenter.default.addObserver(forName: instantPageCodeHighlightDidUpdate, object: nil, queue: .main) { [weak self] in
            if let keys = $0.object as? Set<InstantPageCodeHighlightKey> { self?.refreshHighlights(keys: keys) }
        }
    }

    deinit {
        if let highlightObserver { NotificationCenter.default.removeObserver(highlightObserver) }
    }

    public func update(layout: InstantPageV2Layout, theme: InstantPageTheme) {
        current = (layout, theme)
        for scope in ["article-paragraph", "article-thinking", "article-inline", "article-band", "article-button"] { registry.removeScope(scope) }
        paragraphs.removeAll(keepingCapacity: true)
        texts.removeAll(keepingCapacity: true)
        links.removeAll(keepingCapacity: true)
        emoji.removeAll(keepingCapacity: true)
        formulas.removeAll()
        highlights = layout.codeHighlights
        refreshHighlights()
        publishPalette(theme)
        let facts = layout.blocks(theme: theme, formula: formulas.add)
        set("blocks", .list(facts.blocks))
        set("expanded", .record(LoomRecord()))
        set("anchors", .list(layout.anchors()))
        view.runtime.handle("layoutTables", [.list(facts.tables)])
        publishButtons(layout, theme: theme)
        refreshText()
        publishHosted(layout, theme: theme)
    }

    private func set(_ name: String, _ value: Value) { view.runtime.set(name, value) }
    private func isTrue(_ name: String) -> Bool { view.runtime.value(of: name)?.isTruthy == true }
    private var concealsSpoilers: Bool { !isTrue("revealed") }
    private var selectionInk: CGColor { theme.colors.selectText.cgColor }

    private func publishScale(_ window: NSWindow?) {
        set("scale", .double(Double(window?.backingScaleFactor ?? System.backingScale)))
    }

    private func publishPalette(_ theme: InstantPageTheme) {
        publishScale(view.window)
        set("foreground", theme.textCategories.paragraph.color.articleColor)
        set("placeholder", theme.codeBlockBackgroundColor.articleColor)
        set("linkInk", theme.linkColor.articleColor)
        set("markerSize", .double(theme.textCategories.paragraph.font.size))
        set("scrollerHeight", .double(v2TableScrollerHeight))
        set("buttonPalette", .record([
            "fill": theme.tableHeaderColor.articleColor, "ink": theme.panelPrimaryColor.articleColor, "link": theme.linkColor.articleColor,
            "primaryFill": theme.checkboxFill.articleColor, "primaryInk": theme.checkboxForeground.articleColor,
            "danger": theme.buttonDangerColor.articleColor, "success": theme.buttonSuccessColor.articleColor,
            "inlineFill": theme.panelBackgroundColor.articleColor, "inlineInk": theme.panelAccentColor.articleColor
        ]))
    }
}

private extension ArticlePreview {
    func perform(_ name: String, _ arguments: [Value]) {
        switch name {
        case "open":
            if let link = arguments.first?.asString.flatMap({ links[$0] }) { openUrl?(link, arguments.last?.isTruthy == true) }
        case "button":
            if let button = arguments.first?.asString.flatMap({ buttons[$0] }), button.isEnabled, view.window != nil { buttonTapped?(button.button) }
        case "unsupported":
            if view.window != nil { unsupportedTapped?() }
        case "copy":
            guard let index = arguments.first?.asInt, let items = current?.layout.items, items.indices.contains(index), case let .codeBlock(block) = items[index] else { return }
            Platform.current.pasteboard.copy(block.textItem.text.string)
            if let window = view.window as? Window { LoomAppUI.toast(localizedString("Share.Link.Copied"), for: window) }
        case "select":
            guard arguments.count == 4, let id = arguments[0].asString, let line = arguments[1].asInt, let x = arguments[2].asFiniteDouble else { return }
            if !select(id, line: line, x: x, byWord: arguments[3].isTruthy) { forwardPress() }
        case "clearSelection":
            clearSelection()
        case "pass":
            forwardPress()
        case "revealText":
            current?.layout.forEachVisibleText { $0.isSpoilerRevealed = true }
            refreshText()
        case "anchorTooltip":
            guard arguments.count == 4, let text = arguments[0].asString else { return }
            let place = arguments.dropFirst().map { $0.asFiniteDouble ?? 0 }
            LoomTooltip.show(at: .init(view: view, rect: CGRect(x: place[0], y: place[1], width: 0, height: place[2])), text: text)
        default:
            break
        }
    }

    func route(_ event: NSEvent, at point: CGPoint) -> Bool {
        switch event.type {
        case .leftMouseDown:
            if !replaysPress { pressEvent = event }
            forwards = false
            set("clicks", .int(event.clickCount))
            set("pressPoint", .list([.double(point.x), .double(point.y)]))
            let target = view.deepestElement(at: point) { !$0.style.disabled && ($0.style.onTap != nil || $0.style.onPress != nil) }
            if let target {
                if target.style.id.contains("/spoiler.") { return view.runtime.handle("reveal") }
                return replaysPress ? false : replay(event, on: target)
            }
            view.runtime.handle("pressOutside")
            forwardPress()
            return true
        case .leftMouseDragged:
            if forwards { view.nextResponder?.mouseDragged(with: event) }
        case .leftMouseUp:
            if forwards { view.nextResponder?.mouseUp(with: event) }
            forwards = false
        default:
            break
        }
        return false
    }

    func replay(_ event: NSEvent, on target: Element) -> Bool {
        guard event.modifierFlags.contains(.control), ["iBeam", "pointingHand", "arrow"].contains(target.style.cursor),
              let press = NSEvent.mouseEvent(with: .leftMouseDown, location: event.locationInWindow, modifierFlags: event.modifierFlags.subtracting(.control),
                                             timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber,
                                             clickCount: event.clickCount, pressure: event.pressure) else { return false }
        replaysPress = true
        defer { replaysPress = false }
        view.mouseDown(with: press)
        return true
    }

    func forwardPress() {
        guard let pressEvent else { return }
        ChatMessageContentHooks.shared.clearChatTextSelection()
        guard !isSection else { return }
        forwards = true
        view.nextResponder?.mouseDown(with: pressEvent)
    }

    func scroll(_ event: NSEvent) -> Bool {
        let point = view.convert(event.locationInWindow, from: nil)
        view.runtime.handle("wheel", [.double(point.x), .double(point.y), .double(event.scrollingDeltaX), .double(event.scrollingDeltaY)])
        guard isTrue("wheelTaken") else { return false }
        view.updateNow()
        return true
    }

    func select(_ id: String, line: Int, x: CGFloat, byWord: Bool) -> Bool {
        guard let text = texts[id], text.lines.indices.contains(line), let range = text.selectionRange(line: text.lines[line], x: x, byWord: byWord) else { return false }
        ChatMessageContentHooks.shared.clearChatTextSelection()
        text.select(range)
        view.runtime.handle("selectionChanged", [.bool(true)])
        refreshText()
        return true
    }

    func clearSelection() {
        current?.layout.forEachVisibleText { $0.lines.forEach { $0.selectRect = .zero } }
        for body in bodies.values {
            body.view.runtime.handle("selectionChanged", [.bool(false)])
            body.clearSelection()
        }
        refreshText()
    }

    func refreshHighlights(keys: Set<InstantPageCodeHighlightKey>? = nil) {
        for highlight in highlights where keys?.contains(highlight.key) ?? true {
            highlight.refresh(owner: self) { [weak self, weak highlight] changed in
                guard changed, let self, let highlight, self.highlights.contains(where: { $0 === highlight }), !self.highlightRefreshPending else { return }
                self.highlightRefreshPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
                    self?.highlightRefreshPending = false
                    self?.refreshText(code: true)
                }
            }
        }
    }
}

private extension ArticlePreview {
    func layer(_ source: String) -> (any LoomHostedLayer)? {
        if source.hasPrefix(Self.dustPrefix) { return current.map { ArticleDust(color: $0.theme.textCategories.paragraph.color.cgColor) } }
        guard let context, let end = source.lastIndex(of: ":"), let ink = emoji[String(source[..<end])] else { return nil }
        return LoomAnimatedEmoji(InlineStickerItemLayer(
            account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: ink.emoji, size: ink.rect.size, playPolicy: .loop,
            getColors: { $0.isCustomTemplateEmoji || ink.emoji.color != nil ? [LottieColor(keyPath: "", color: ink.color)] : [] }, textColor: ink.color
        ))
    }

    func publishHosted(_ layout: InstantPageV2Layout, theme: InstantPageTheme) {
        var kept: [Int: ArticlePreview] = [:]
        var frames: [Value] = []
        for case let .details(item) in layout.items where item.isExpanded {
            guard let inner = item.innerLayout, let body = bodies[item.index] ?? ArticlePreview() else { continue }
            body.openUrl = { [weak self] in self?.openUrl?($0, $1) }
            body.buttonTapped = { [weak self] in self?.buttonTapped?($0) }
            body.unsupportedTapped = { [weak self] in self?.unsupportedTapped?() }
            body.isSection = true
            body.mediaContentConfig = mediaContentConfig
            body.context = context
            let frame = CGRect(x: item.frame.minX, y: item.frame.minY + item.titleFrame.maxY, width: item.frame.width, height: inner.contentSize.height)
            body.view.frame = frame
            body.update(layout: inner, theme: theme)
            kept[item.index] = body
            frames.append(frame.articleFrame(["index": .int(item.index)]))
        }
        bodies = kept
        set("bodies", .list(frames))
        set("mediaReady", .bool(context != nil && mediaContentConfig != nil))
        view.runtime.handle("mediaChanged", [.list(layout.attachments)])
        view.updateNow()
    }

    func hosted(_ element: Element) -> (any LoomNativeControl)? {
        let fields = element.style.image.split(separator: ":").map(String.init)
        switch fields.first {
        case "articleBody":
            return fields.last.flatMap(Int.init).flatMap { bodies[$0] }.map { ArticleAttachment($0.view, $0) }
        case "articleMedia":
            guard let item = item(element) else { return nil }
            if case .mediaPlaceholder = item {
                return ArticleSlides.make(frame: item.frame).map {
                    ArticleAttachment($0, $0, apply: { [weak self] in self?.showSlides($0, element: $1) }, clean: { ArticleSlides.of($0)?.clean() })
                }
            }
            return ChatMessageContentHooks.shared.makeMediaView(item.frame).map {
                ArticleAttachment($0.view, $0, apply: { [weak self] in self?.showMedia($0, element: $1) }, clean: { $0.clear() })
            }
        default:
            return nil
        }
    }

    func item(_ element: Element) -> InstantPageV2LaidOutItem? {
        let fields = element.style.image.split(separator: ":")
        guard fields.count == 5, let index = Int(fields[1]), let items = current?.layout.items, items.indices.contains(index) else { return nil }
        return items[index]
    }

    func showSlides(_ view: LoomView, element: Element) {
        guard let context, let mediaContentConfig, case let .mediaPlaceholder(item)? = item(element), let slides = ArticleSlides.of(view) else { return }
        slides.cornerRadius = item.cornerRadius
        slides.configure(medias: item.slideshowMedias, context: context, config: mediaContentConfig, size: item.frame.size)
    }

    func showMedia(_ view: any ChatMediaHostView, element: Element) {
        guard let context, let item = item(element).flatMap(ArticleMedia.init) else { return }
        guard let (parent, parameters) = mediaContentConfig?(item.media, item.frame.size, item.index, item.isFile) else {
            view.clear()
            return
        }
        let fields = element.style.image.split(separator: ":")
        view.update(with: item.media, size: item.frame.size, context: context, parent: parent, parameters: parameters,
                    spoiler: fields[3] == "1", payAmount: nil, squareCorners: fields[4] == "1", isFile: item.isFile)
    }
}

private extension ArticlePreview {
    func publishButtons(_ layout: InstantPageV2Layout, theme: InstantPageTheme) {
        let previous = buttons
        buttons.removeAll(keepingCapacity: true)
        var rows: [Value] = []
        for case let (index, .buttonRow(row)) in layout.items.enumerated() {
            for (position, entry) in row.buttons.enumerated() {
                rows.append(button("article-button.\(index).\(position)", entry.attachment, theme: theme, inline: false,
                                   frame: entry.frame.offsetBy(dx: row.frame.minX, dy: row.frame.minY)))
            }
        }
        if let pressed = view.runtime.value(of: "pressedButton")?.asString, buttons[pressed] !== previous[pressed] { set("pressedButton", "") }
        set("articleButtons", .list(rows))
    }

    func refreshText(code: Bool = false) {
        guard let current else { return }
        let theme = current.theme
        var tables: [Value] = []
        var index = 0
        var thinkingIndex = 0

        func text(_ item: InstantPageTextItem, at origin: CGPoint, kind: String = "paragraph") -> Value {
            let id = kind == "thinking" ? "article-thinking/\(thinkingIndex)" : "article-paragraph/\(index)"
            if kind == "thinking" { thinkingIndex += 1 } else { index += 1 }
            return paragraph(item, id: id, kind: kind, at: origin, theme: theme, code: code)
        }

        func runs(_ items: [InstantPageV2LaidOutItem], origin: CGPoint = .zero, topLevel: Bool = false) -> [Value] {
            func place(_ frame: CGRect, _ inner: CGRect = .zero) -> CGPoint {
                CGPoint(x: origin.x + frame.minX + inner.minX, y: origin.y + frame.minY + inner.minY)
            }
            return items.flatMap { item -> [Value] in
                switch item {
                case let .text(b):
                    return [text(b.textItem, at: place(b.frame), kind: b.isThinking && topLevel ? "thinking" : "paragraph")]
                case let .details(b):
                    return [text(b.titleTextItem, at: place(b.frame, b.titleTextItem.frame), kind: topLevel ? "title" : "paragraph")]
                case let .codeBlock(b):
                    return [text(b.textItem, at: place(b.frame, b.textItem.frame))]
                case let .table(t) where topLevel:
                    let title = runs(t.titleSubLayout?.items ?? [])
                    let cells = t.cells.enumerated().map { index, cell in
                        cell.frame.articleFrame(["index": .int(index), "paragraphs": .list(runs(cell.subLayout?.items ?? []))])
                    }
                    tables.append(.record(["title": .list(title), "cells": .list(cells)]))
                    return []
                case let .table(t):
                    let title = t.titleFrame ?? .zero
                    return runs(t.titleSubLayout?.items ?? [], origin: place(t.frame, title))
                        + t.cells.flatMap { runs($0.subLayout?.items ?? [], origin: place(t.frame, $0.frame.offsetBy(dx: 0, dy: title.height))) }
                case let .buttonRow(row) where !topLevel:
                    index += 1
                    let id = "article-row/\(index - 1)"
                    let pills = row.buttons.enumerated().map { button("\(id).\($0)", $1.attachment, theme: theme, inline: false, frame: $1.frame) }
                    return [CGRect(origin: place(row.frame), size: row.frame.size).articleFrame(["id": .string(id), "kind": "row", "buttons": .list(pills)])]
                case let .unsupported(b):
                    index += 1
                    return [band("article-band/\(index - 1)", b, at: origin)]
                default:
                    return []
                }
            }
        }

        set("paragraphs", .list(runs(current.layout.items, topLevel: true)))
        set("tableText", .list(tables))
    }

    func paragraph(_ item: InstantPageTextItem, id: String, kind: String, at origin: CGPoint, theme: InstantPageTheme, code: Bool) -> Value {
        let selection = item.lines.compactMap { $0.selectRect.isEmpty ? nil : $0.selectRect }
        let concealed = concealsSpoilers && item.lines.contains { !$0.spoilerItems.isEmpty }
        if let saved = paragraphs[id], saved.selection == selection, saved.concealed == concealed, !(code && item.codeHighlight != nil) { return saved.value }
        if paragraphs.removeValue(forKey: id) != nil { registry.unregister(id) }
        texts[id] = item

        let frames = item.lines.map(item.alignedLineFrame)
        var lines: [Value] = [], marks: [Value] = [], images: [Value] = [], pills: [Value] = []
        var spoilers: [(range: NSRange, rect: CGRect)] = []
        var strikes: [[(rect: CGRect, color: CGColor)]] = []
        for (index, (line, frame)) in zip(item.lines, frames).enumerated() {
            let runs = line.links(in: item.text).enumerated().map { position, link -> Value in
                let key = "\(id)/link.\(index).\(position)"
                let span = line.pointerSpan(link.range, in: item.text)
                links[key] = link.item
                return .record(["id": .string(key), "x": .double(span.x), "w": .double(span.width), "url": .string(link.item.url),
                                "decoded": link.item.url.removingPercentEncoding.map(Value.string) ?? .null, "address": .bool(link.item.tonAddress != nil),
                                "shown": .string((item.text.string as NSString).substring(with: link.range))])
            }
            lines.append(frame.articleFrame(["index": .int(index), "links": .list(runs)]))
            marks += line.markedItems.filter { $0.color.alphaComponent > 0 }.map { $0.frame.offsetBy(dx: frame.minX, dy: 0).articleFrame(["color": $0.color.articleColor]) }
            images += line.formulaItems.map { $0.frame.offsetBy(dx: frame.minX, dy: 0).articleFrame(["source": .string(formulas.add($0.attachment.rendered.image))]) }
            spoilers += line.spoilerItems.map { ($0.range, $0.frame.offsetBy(dx: frame.minX, dy: 0)) }
            strikes.append(line.strikethroughItems.map {
                (CGRect(x: $0.frame.minX + frame.minX, y: $0.frame.minY + floor(frame.height / 2 + 1), width: $0.frame.width, height: 1), $0.color.cgColor)
            })
            pills += line.buttonItems.enumerated().map {
                button("\(id)/\(index)/\($0)", $1.attachment, theme: theme, inline: true, frame: $1.frame.offsetBy(dx: frame.minX, dy: 0))
            }
        }

        let shift = kind == "title" ? CGPoint(x: -item.frame.minX, y: -item.frame.minY) : .zero
        let shaped = item.codeHighlight?.lines ?? item.lines.map(\.line)
        let host = item.label.hostLayout(
            lines: shaped, origins: frames.map { CGPoint(x: $0.minX, y: $0.maxY) }, size: item.frame.size, lineHeight: item.lines.first?.frame.height ?? 0,
            paletteIdentity: view.theme.identity, spoilers: concealed ? spoilers : [], spoilerColor: NSColor.clear.cgColor,
            lineFills: strikes.allSatisfy(\.isEmpty) ? [] : strikes
        )
        let value = CGRect(origin: origin, size: item.frame.size).articleFrame([
            "id": .string(id), "kind": .string(kind), "concealed": .bool(concealed),
            "spans": spans(id, item.text.string, host.map {
                selection.isEmpty ? $0 : $0.withHighlight(selection, color: selectionInk)
            }, concealed: concealed),
            "lines": .list(lines), "marks": .list(marks), "formulas": .list(images), "buttons": .list(pills),
            "spoilers": .list(spoilers.map { $0.rect.offsetBy(dx: shift.x, dy: shift.y).articleFrame() }),
            "emoji": emojiFacts(ArticleEmojiInk.text(item, theme: theme), owner: id, shift: shift)
        ])
        paragraphs[id] = (selection, concealed, value)
        return value
    }

    func emojiFacts(_ inks: [ArticleEmojiInk], owner: String, shift: CGPoint = .zero) -> Value {
        .list(inks.enumerated().map { index, ink in
            let source = ink.source(owner, index)
            emoji[source] = ink
            return ink.rect.offsetBy(dx: shift.x, dy: shift.y).articleFrame(["source": .string(source)])
        })
    }

    func spans(_ id: String, _ string: String, _ layout: LoomHostTextLayout?, concealed: Bool = false) -> Value {
        if let layout, layout.supported, let generation = registry.admit([(id, layout)])?.first {
            return LoomHostText.spans(id: id, generation: generation, text: string)
        }
        return concealed || string.isEmpty ? .list([]) : .list([.record(["text": .string(string)])])
    }

    func band(_ id: String, _ band: InstantPageV2UnsupportedItem, at origin: CGPoint) -> Value {
        let data = band.layout
        let bounds = band.frame.size.bounds
        func label(_ name: String, _ layout: LoomCoreTextBackend.LabelLayout?, _ color: String) -> Value {
            guard let layout else { return .null }
            let label = layout.label
            let shaped = label.hostLayout(lines: layout.lines, origins: layout.origins, size: layout.size, lineHeight: layout.size.height,
                                          paletteIdentity: view.theme.identity)
            registry.unregister("\(id)/\(name)")
            return layout.size.bounds.articleFrame(["spans": spans("\(id)/\(name)", label.string, shaped), "color": .string(color)])
        }
        return band.frame.offsetBy(dx: origin.x, dy: origin.y).articleFrame([
            "id": .string(id), "kind": "unsupported",
            "row": data.rowRect(in: bounds).articleFrame(), "icon": data.iconRect(in: bounds).articleFrame(), "pill": data.pillRect(in: bounds).articleFrame(),
            "background": data.isFlat ? .string(data.pillColor) : .null, "iconBackground": data.isFlat ? .string(data.iconColor) : .null,
            "iconForeground": .string(data.actionColor), "labelGap": .double(data.labelGap), "lineGap": .double(data.lineGap),
            "title": label("title", data.titleLayout, data.titleColor), "subtitle": label("subtitle", data.subtitleLayout, data.subtitleColor),
            "action": label("action", data.actionLayout, data.actionColor)
        ])
    }

    func button(_ id: String, _ attachment: InstantPageInlineButtonAttachment, theme: InstantPageTheme, inline: Bool, frame: CGRect) -> Value {
        buttons[id] = attachment
        let label = attachment.labelString.buttonLabel()
        let line = label.line
        let ink = CTLineGetImageBounds(line, nil)
        let width = attachment.size.width - attachment.horizontalPadding * 2
        let textID = (inline ? "article-inline/" : "article-button/") + id
        let layout = label.hostLayout(lines: [line], origins: [CGPoint(x: 0, y: attachment.ascent)], size: CGSize(width: width, height: attachment.size.height),
                                      lineHeight: attachment.size.height, paletteIdentity: view.theme.identity)
        registry.unregister(textID)
        var strike: [Value] = []
        attachment.labelString.strikes { range in
            let a = CTLineGetOffsetForStringIndex(line, range.location, nil)
            let b = CTLineGetOffsetForStringIndex(line, NSMaxRange(range), nil)
            if a != b { strike.append(.list([.double(min(a, b)), .double(abs(b - a))])) }
        }
        let url: String? = switch attachment.button.action {
        case let .url(url), let .urlAuth(url, _), let .openWebView(url, _): url
        default: nil
        }
        let icon = instantPageButtonActionIcon(attachment.icon)
        return frame.articleFrame([
            "id": .string(id), "style": .string(attachment.button.color.map { "\($0)" } ?? "default"), "link": .bool(attachment.button.isLink),
            "emojiOnly": .bool(attachment.isEmojiOnly), "enabled": .bool(attachment.isEnabled), "label": .string(label.string),
            "url": url.map(Value.string) ?? .null, "decoded": url?.removingPercentEncoding.map(Value.string) ?? .null,
            "spans": spans(textID, label.string, layout), "inline": .bool(inline), "plain": .bool(attachment.presentation == .plain),
            "plainInk": attachment.labelString.spans.first?.color?.articleColor ?? .null, "labelWidth": .double(width), "labelHeight": .double(attachment.size.height),
            "labelPad": .double(attachment.horizontalPadding), "ascent": .double(attachment.ascent),
            "inkY": ink.isEmpty || ink.isInfinite ? .null : .double(ink.midY), "strike": .list(strike),
            "icon": icon.flatMap { _ in attachment.icon }.map { .string("articleAction.\($0)") } ?? .null,
            "iconWidth": .double(CGFloat(icon?.width ?? 0) / System.backingScale), "iconHeight": .double(CGFloat(icon?.height ?? 0) / System.backingScale),
            "emoji": emojiFacts(ArticleEmojiInk.button(attachment, frame: frame, inline: inline, theme: theme), owner: id)
        ])
    }
}
