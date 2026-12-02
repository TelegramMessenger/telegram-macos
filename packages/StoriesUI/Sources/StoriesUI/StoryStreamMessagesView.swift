import Cocoa
import CoreText
import TelegramCallsCore
import TGUIKit
import TelegramMedia
import SwiftSignalKit
import TelegramCore
import Postbox
import AvatarUI
import ChatUI
import LocalAnimations
import Localization
import StarsUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import EmojiReplacements
import Strings
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI

extension GroupCallMessagesContext.Message {
    func withPaidStars(_ paidStars: Int64?) -> GroupCallMessagesContext.Message {
        return .init(id: self.id, stableId: self.stableId, isIncoming: self.isIncoming, author: self.author, isFromAdmin: self.isFromAdmin, text: self.text, entities: self.entities, date: self.date, lifetime: self.lifetime, paidStars: paidStars)
    }
}

struct StoryLiveStreamStarConfig {
    let period: Int
    let length: Int
    let emojis: Int
}



func getEffectiveStarConfig(for value: Int64) -> StoryLiveStreamStarConfig {
    if value >= 10_000 {
        return .init(period: 3600, length: 400, emojis: 20)
    }
    if value >= 2_000 {
        return .init(period: 1800, length: 280, emojis: 10)
    }
    if value >= 500 {
        return .init(period: 900, length: 200, emojis: 7)
    }
    if value >= 250 {
        return .init(period: 600, length: 150, emojis: 4)
    }
    if value >= 100 {
        return .init(period: 300, length: 110, emojis: 3)
    }
    if value >= 50 {
        return .init(period: 120, length: 80, emojis: 2)
    }
    if value >= 10 {
        return .init(period: 60, length: 60, emojis: 1)
    }
    return .init(period: 30, length: 30, emojis: 0)
}




struct StoryStreamCaption {
    let text: NSAttributedString
    let layout: LoomHostTextLayout?
    var size: CGSize { layout?.size ?? .zero }

    init(_ text: NSAttributedString) {
        self.text = text
        layout = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural)
    }
}

struct StoryStreamStarsText {
    enum Style {
        case amount
        case badge

        var color: NSColor { self == .amount ? .white : .white.withAlphaComponent(0.6) }
        var inset: CGSize { self == .amount ? CGSize(width: 3, height: 2) : .zero }
        var iconOffset: CGPoint { self == .amount ? CGPoint(x: -1, y: 0) : CGPoint(x: 0, y: 1) }
    }

    let text: NSAttributedString
    let layout: LoomHostTextLayout
    let iconFrame: CGRect
    let style: Style

    init?(amount: Int64, style: Style) {
        let text = NSMutableAttributedString(string: clown, attributes: [.foregroundColor: NSColor.clear, .font: NSFont.normal(.text)])
        let iconRange = text.range
        let title = style == .amount ? String(amount) : amount.prettyNumber
        text.append(.initialize(string: title, color: style.color, font: .normal(style == .amount ? .text : .small)))
        let shape = TextSystem.shapeAttributedParagraph(text, width: .greatestFiniteMagnitude, defaultFont: .normal(.text))
        guard let line = shape.lines.first else { return nil }
        let penOffset = style == .amount ? CTLineGetPenOffsetForFlush(line.line, 0.5, Double(shape.size.width)) : 0
        let origin = CGPoint(x: line.frame.minX + penOffset, y: line.frame.minY)
        guard let layout = LoomHostTextLayout(lines: [line.line], origins: [origin], size: shape.size,
                                              lineHeight: shape.lineHeight, string: text, paletteIdentity: 0, supported: true),
              let iconFrame = layout.embeddedRect(for: iconRange) else { return nil }
        self.text = NSAttributedString(attributedString: text)
        self.layout = layout
        self.iconFrame = iconFrame.offsetBy(dx: style.iconOffset.x, dy: style.iconOffset.y)
        self.style = style
    }
}

struct StoryStreamBodyText {
    static let rasterOutset = CGSize(width: 2, height: 3)

    let text: NSAttributedString
    let layout: LoomHostTextLayout

    private static let metadata: Set<NSAttributedString.Key> = [
        .link, TextInputAttributes.textUrl, TextInputAttributes.textMention, TextInputAttributes.monospace, TextInputAttributes.quote,
        TextInputAttributes.embedded, TextInputAttributes.customEmoji, TextInputAttributes.formattedDate,
    ]
    private static let shapingAttributes = metadata.union([
        .font, .foregroundColor, TextInputAttributes.bold, TextInputAttributes.italic,
        .strikethroughStyle, TextInputAttributes.strikethrough, .underlineStyle, TextInputAttributes.underline,
        TextInputAttributes.spoiler, TextInputAttributes.code,
        .paragraphStyle, .kern, .ligature, .baselineOffset, .writingDirection,
    ])
    private static let vouchedAttributes = Set(metadata.union([.writingDirection]).map(\.rawValue))

    init?(text: NSAttributedString, width: CGFloat, cutout: CGSize?, emojiIdentifier: ((Int, InlineStickerItem, NSColor) -> String?)? = nil) {
        var hasStrike = false
        var hasUnderline = false
        var hasSpoilers = false
        var nonShapingAttributes: [(key: NSAttributedString.Key, range: NSRange)] = []
        text.enumerateAttributes(in: text.range, options: .longestEffectiveRangeNotRequired) { attributes, range, _ in
            for key in attributes.keys where !Self.shapingAttributes.contains(key) {
                nonShapingAttributes.append((key, range))
            }
            hasStrike = hasStrike || attributes[.strikethroughStyle] != nil
            hasUnderline = hasUnderline || attributes[.underlineStyle] != nil || attributes[TextInputAttributes.underline] != nil
            hasSpoilers = hasSpoilers || attributes[TextInputAttributes.spoiler] != nil
        }
        var quotes: [(range: NSRange, data: TextViewBlockQuoteData, title: LoomHostTextLayout?)] = []
        text.enumerateAttribute(TextInputAttributes.quote, in: text.range) { value, range, _ in
            guard let quote = value as? TextViewBlockQuoteData else { return }
            let title = quote.header?.0.attributedString.flatMap(Self.layoutQuoteTitle)
            quotes.append((range, quote, title))
        }
        var embedded: [(range: NSRange, item: InlineStickerItem)] = []
        text.enumerateAttribute(TextInputAttributes.embedded, in: text.range) { value, range, _ in
            if let item = value as? InlineStickerItem {
                embedded.append((range, item))
            }
        }
        let shapeSource: NSAttributedString
        if hasStrike || !embedded.isEmpty || !nonShapingAttributes.isEmpty {
            let prepared = NSMutableAttributedString(attributedString: text)
            for (key, range) in nonShapingAttributes {
                prepared.removeAttribute(key, range: range)
            }
            if hasStrike {
                prepared.removeAttribute(.strikethroughStyle, range: text.range)
            }
            for (range, _) in embedded {
                prepared.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
            }
            shapeSource = prepared
        } else {
            shapeSource = text
        }
        let defaultFont = NSFont.normal(.text)
        let blockInputs = quotes.map { quote in
            let headerSize = quote.data.header.map { header in
                CGSize(width: quote.title?.size.width ?? header.0.size.width, height: 20)
            } ?? .zero
            return TextSystem.AttributedParagraphBlock(range: quote.range, padding: quote.data.space, trailingInset: 20, headerSize: headerSize)
        }
        let shape = TextSystem.shapeAttributedParagraph(shapeSource, width: width, blocks: blockInputs, defaultFont: defaultFont, topLeadingCutout: cutout)
        let blocks = shape.blocks.map { ($0.frame, quotes[$0.index].data, quotes[$0.index].title) }
        let placements = shape.lines.map { line in
            let penOffset = CTLineGetPenOffsetForFlush(line.line, line.flush, Double(shape.size.width))
            let rtlInset: CGFloat = line.flush == 1 && blocks.contains(where: { $0.0.contains(line.frame.origin) }) ? 28 : 0
            let origin = CGPoint(x: line.frame.minX + penOffset - rtlInset, y: line.frame.minY)
            return (origin: origin, attachmentOffset: rtlInset)
        }
        let origins = placements.map(\.origin)
        let lineFills = hasStrike || hasUnderline ? Self.ruleFills(text: text, shape: shape, origins: origins, defaultFont: defaultFont) : []
        let spoilerRects = hasSpoilers ? Self.spoilerRects(text: text, shape: shape) : []
        let spoilerColor = spoilerRects.isEmpty ? nil : presentation.colors.text.withAlphaComponent(1).cgColor
        let rasterBounds = CGRect(origin: .zero, size: shape.size).insetBy(dx: -Self.rasterOutset.width, dy: -Self.rasterOutset.height)
        let spoilerMask = spoilerRects.isEmpty ? nil : CGRect(origin: .zero, size: rasterBounds.size)
        let decoration = Self.decoration(for: blocks, clip: spoilerMask == nil ? nil : rasterBounds)
        self.text = NSAttributedString(attributedString: text)
        let shapedLines = shape.lines.map(\.line)
        func makeLayout(emojis: [(range: NSRange, id: String, rect: CGRect)]) -> LoomHostTextLayout? {
            LoomHostTextLayout(lines: shapedLines, origins: origins, size: shape.size,
                               lineHeight: shape.lineHeight, string: shapeSource, paletteIdentity: 0, supported: true,
                               vouchedKeys: Self.vouchedAttributes,
                               spoilers: spoilerRects, spoilerColor: spoilerColor,
                               emojis: emojis,
                               decoration: decoration, lineFills: lineFills, spoilerMaskBounds: spoilerMask)
        }
        guard var layout = makeLayout(emojis: []) else {
            let plainText = NSMutableAttributedString(string: text.string)
            text.enumerateAttributes(in: text.range) { attributes, range, _ in
                plainText.setAttributes([
                    .font: attributes[.font] as? NSFont ?? defaultFont,
                    .foregroundColor: attributes[.foregroundColor] as? NSColor ?? presentation.colors.text,
                ], range: range)
            }
            guard let fallback = TextSystem.shapeAttributedText(plainText, maxWidth: max(1, width), alignment: .natural) else { return nil }
            self.layout = fallback
            return
        }
        if let emojiIdentifier, !embedded.isEmpty {
            let fallbackColor = text.length > 0 ? text.attribute(.foregroundColor, at: text.length - 1, effectiveRange: nil) as? NSColor : nil
            var emojis: [(range: NSRange, id: String, rect: CGRect)] = []
            var index = 0
            for (range, item) in embedded {
                guard let rect = layout.embeddedRect(for: range), rect.width > 10,
                      let line = shape.lines.firstIndex(where: { NSIntersectionRange($0.range, range) == range }),
                      case let .attribute(emoji) = item.source else { continue }
                let color = emoji.color ?? fallbackColor ?? theme.colors.text
                if let id = emojiIdentifier(index, item, color) {
                    emojis.append((range, id, rect.offsetBy(dx: placements[line].attachmentOffset, dy: 0)))
                }
                index += 1
            }
            if !emojis.isEmpty, let resolved = makeLayout(emojis: emojis) {
                layout = resolved
            }
        }
        self.layout = layout
    }

    private static func layoutQuoteTitle(_ title: NSAttributedString) -> LoomHostTextLayout? {
        let visible = NSMutableAttributedString(string: title.string)
        title.enumerateAttributes(in: title.range) { attributes, range, _ in
            visible.addAttributes([
                .font: attributes[.font] as? NSFont ?? .medium(.text),
                .foregroundColor: attributes[.foregroundColor] as? NSColor ?? presentation.colors.text,
            ], range: range)
        }
        return TextSystem.shapeAttributedText(visible, maxWidth: .greatestFiniteMagnitude, alignment: .leading, lineLimit: 1)
    }

    private static func decoration(for blocks: [(frame: CGRect, data: TextViewBlockQuoteData, title: LoomHostTextLayout?)], clip: CGRect?) -> LoomHostTextDecoration? {
        guard !blocks.isEmpty || clip != nil else { return nil }
        let bounds = blocks.reduce(CGRect.null) { $0.union($1.frame) }
        return LoomHostTextDecoration(bounds: bounds.isNull ? .zero : bounds, drawsLiveWithConcealedSpoilers: !blocks.isEmpty) { context, pass, draw in
            context.saveGState()
            if pass == .full {
                for block in blocks {
                    drawBlock(block.frame, data: block.data, title: block.title, in: context)
                }
            }
            if let clip {
                context.clip(to: clip)
            }
            draw()
            context.restoreGState()
        }
    }

    private static func drawBlock(_ frame: CGRect, data: TextViewBlockQuoteData, title: LoomHostTextLayout?, in context: CGContext) {
        let radius: CGFloat = 3
        let blockColor = data.isCode ? data.colors.tertiary ?? data.colors.main : data.colors.main
        context.setFillColor(blockColor.withAlphaComponent(data.isCode ? 0.25 : 0.1).cgColor)
        context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
        if !data.isCode {
            let icon = TextViewBlockQuoteData.displayIcon
            let size = icon.backingSize
            let iconRect = CGRect(x: frame.maxX - 4 - size.width, y: frame.minY + 4, width: size.width, height: size.height)
            context.saveGState()
            context.translateBy(x: iconRect.midX, y: iconRect.midY)
            context.scaleBy(x: 1, y: -1)
            context.translateBy(x: -iconRect.midX, y: -iconRect.midY)
            context.clip(to: iconRect, mask: icon)
            context.setFillColor(data.colors.main.cgColor)
            context.fill(iconRect)
            context.restoreGState()
        }
        drawBlockQuoteLine(ctx: context, blockFrame: frame, radius: radius, lineWidth: 3, tintColor: data.colors.main,
                           secondaryTintColor: data.colors.secondary, tertiaryTintColor: data.colors.tertiary)
        if let title {
            drawBlockHeader(title, frame: frame, color: data.colors.main, radius: radius, in: context)
        }
    }

    private static func drawBlockHeader(_ title: LoomHostTextLayout, frame: CGRect, color: NSColor,
                                        radius: CGFloat, in context: CGContext) {
        let headerHeight: CGFloat = 22
        let header = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: headerHeight)
        context.setFillColor(color.withAlphaComponent(0.2).cgColor)
        context.drawRoundedRect(rect: header, topLeftRadius: radius, topRightRadius: radius)
        context.saveGState()
        let smooth = abs(context.ctm.a) == 1
        context.setAllowsFontSmoothing(smooth)
        context.setShouldSmoothFonts(smooth)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let x = frame.minX + 8
        let y = frame.minY + (headerHeight - title.size.height) / 2 - 1
        for (line, origin) in zip(title.lines, title.origins) {
            drawShapedTextLine(line, in: context, at: CGPoint(x: x + origin.x, y: y + origin.y))
        }
        context.restoreGState()
        if let image = TextViewBlockQuoteData.displayCopyIcon(color) {
            let size = image.backingSize
            context.draw(image, in: CGRect(x: frame.width - size.width - 3,
                                           y: frame.minY + (headerHeight - size.height) / 2,
                                           width: size.width, height: size.height))
        }
    }

    private static func spoilerRects(text: NSAttributedString, shape: TextSystem.AttributedParagraphShape) -> [(range: NSRange, rect: CGRect)] {
        var ranges: [NSRange] = []
        text.enumerateAttribute(TextInputAttributes.spoiler, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value != nil { ranges.append(range) }
        }
        return shape.lines.flatMap { line in
            let x = line.frame.minX + (line.flush == 1 ? shape.size.width - line.frame.width : 0)
            let y = line.frame.minY - line.frame.height + 2
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line.line, nil, &descent, &leading)
            let height = line.frame.height + ceil(descent - leading)
            return ranges.compactMap { span -> (range: NSRange, rect: CGRect)? in
                let range = NSIntersectionRange(span, line.range)
                guard range.length > 0 else { return nil }
                let start = CTLineGetOffsetForStringIndex(line.line, range.location, nil)
                let end = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(range), nil)
                return (range, CGRect(x: x + min(start, end), y: y, width: abs(end - start), height: height))
            }
        }
    }

    private static func ruleFills(text: NSAttributedString, shape: TextSystem.AttributedParagraphShape,
                                  origins: [CGPoint], defaultFont: NSFont) -> [[(rect: CGRect, color: CGColor)]] {
        let paragraphFont = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont ?? defaultFont
        return zip(shape.lines, origins).map { line, origin -> [(rect: CGRect, color: CGColor)] in
            var strikes: [(rect: CGRect, color: CGColor)] = []
            var underlines: [(rect: CGRect, color: CGColor)] = []
            text.enumerateAttributes(in: line.range) { attributes, range, _ in
                let strike = attributes[.strikethroughStyle] != nil
                let underline = attributes[.underlineStyle] != nil || attributes[TextInputAttributes.underline] != nil
                guard strike || underline, attributes[TextInputAttributes.customEmoji] == nil else { return }
                let start = floor(CTLineGetOffsetForStringIndex(line.line, range.location, nil))
                let end = ceil(CTLineGetOffsetForStringIndex(line.line, NSMaxRange(range), nil))
                let x = origin.x + min(start, end)
                let width = abs(end - start)
                let color = (attributes[.foregroundColor] as? NSColor ?? presentation.colors.text).cgColor
                if strike {
                    let font = attributes[.font] as? NSFont ?? paragraphFont
                    let y = origin.y - CTFontGetCapHeight(font) / 2
                    strikes.append((CGRect(x: x, y: y, width: width, height: .borderSize), color))
                }
                if underline {
                    underlines.append((CGRect(x: x, y: origin.y + 1, width: width, height: .borderSize), color))
                }
            }
            return strikes + underlines
        }
    }
}

final class StoryStreamMessagesView : View {
    private var screen: LoomEmbeddedScreen?
    private var session: StoryStreamSession?
    private var arguments: StoryArguments?
    private var lastHideMessageId: Int64?
    private var rows: [Value] = []
    private var fixedRows: [Value] = []
    private var pushed: Value?
    private let filterDisposable = MetaDisposable()

    var messagesState: GroupCallMessagesContext.State? = nil

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        layer?.masksToBounds = false
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        filterDisposable.dispose()
    }

    private func install(context: any AccountContextProtocol) {
        guard screen == nil, let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
        let session = StoryStreamSession(context: context)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "stories.stream.messages", bundle: .module), environment: environment, account: context as AnyObject, frame: bounds, libraries: LoomLibraries([]), images: session.images.source, layers: StarReactionsLoomLibrary.liveLayers, hostTextRegistry: session.registry) else { return }
        self.screen = screen
        self.session = session
        screen.view.layer?.masksToBounds = false
        screen.view.passesThroughUnpainted = true
        screen.onEvent = { [weak self] name, arguments in
            self?.handle(name, arguments)
        }
        session.onBubblesChanged = { [weak self] in
            self?.push(animated: false)
        }
        addSubview(screen.view)
        applyContentFilter()
        filterDisposable.set(presentationThemeSignal.start(next: { [weak self] _ in
            self?.applyContentFilter()
        }))
    }

    private func applyContentFilter() {
        guard let loom = screen?.view else { return }
        let filter = presentation.contentFilter
        let contentFilter: LoomHostTextContentFilter? = filter.isIdentity ? nil : .init(id: filter, applyBGRA: filter.applyBGRA)
        guard loom.theme.hostTextContentFilter?.id != contentFilter?.id else { return }
        var theme = loom.theme
        theme.hostTextContentFilter = contentFilter
        loom.performPresentationUpdate {
            loom.theme = theme
            loom.updateNow()
        }
    }

    private func handle(_ name: String, _ values: [Value]) {
        guard let id = values.first?.text else { return }
        switch name {
        case "menu", "avatar":
            showMenu(id: id)
        case "focus":
            if let message = session?.target(id: id)?.message {
                focus(message)
            }
        default:
            break
        }
    }

    private func focus(_ message: GroupCallMessagesContext.Message) {
        guard let session, let id = session.rowId(of: message), let loom = screen?.view else { return }
        if loom.reveal(id: id, animated: true, flash: false) {
            session.flash(id: id)
            push(animated: false)
        }
    }

    private func showMenu(id: String) {
        guard let target = session?.target(id: id), let arguments, let event = NSApp.currentEvent ?? screen?.view.menuEvent else { return }
        let menu = StoryViewerLoomMenus.make(presentation: .current(darkAppearance.colors))
        for item in menuItems(for: target.message, text: target.text, full: target.full, arguments: arguments) {
            menu.addItem(item)
        }
        AppMenu.show(menu: menu, event: event, for: self)
    }

    private func menuItems(for message: GroupCallMessagesContext.Message, text: NSAttributedString, full: Bool, arguments: StoryArguments) -> [ContextMenuItem] {
        let context = arguments.context
        let adminId = arguments.interaction.presentation.entryId
        var items: [ContextMenuItem] = []

        if let peer = message.author {
            if let item = AppActions.perform(.featureMakeGroupCallAvatarMenuItem, context, peer._asPeer()) ?? nil { items.append(item) }
            items.append(ContextMenuItem(peer._asPeer().displayTitle, handler: { [weak arguments] in
                arguments?.openPeerInfo(peer.id, nil)
            }, itemImage: MenuAnimation.menu_open_profile.value))
        }

        items.append(ContextSeparatorItem())

        if !text.string.trimmingTrailingSpaces().isEmpty {
            items.append(ContextMenuItem(L.text.copyText, handler: { [weak self] in
                if let window = self?._window {
                    _ = LinkHooks.shared.globalLinkExecutor().copyAttributedString(text)
                    showModalText(for: window, text: L.share.linkCopied)
                }
            }, itemImage: MenuAnimation.menu_copy.value))
        }

        let isSelfMesssage = arguments.interaction.presentation.mediaCall?.state?.sendAs.contains(where: {
            $0.peer.id == message.author?.id
        }) == true || message.author?.id == context.peerId

        if adminId == message.author?.id && !isSelfMesssage, full {
            items.append(ContextMenuItem(L.reportReason.report, handler: { [weak arguments] in
                arguments?.reportMessage(message)
            }, itemImage: MenuAnimation.menu_report.value))
        }

        if adminId == message.author?.id || isSelfMesssage, full {
            items.append(ContextSeparatorItem())
            items.append(ContextMenuItem(L.message.contextDelete, handler: { [weak arguments] in
                arguments?.deleteMessage(message, isSelfMesssage)
            }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))
        }

        return items
    }

    func update(state: GroupCallMessagesContext.State, lastHideMessageId: Int64?, arguments: StoryArguments, animated: Bool) {
        let context = arguments.context
        self.arguments = arguments
        self.messagesState = state
        self.lastHideMessageId = lastHideMessageId

        install(context: context)
        guard let session else { return }

        let presentation = arguments.interaction.presentation
        let myPeerId = presentation.mediaCall?.state?.myPeerId ?? context.peerId
        let minimumPrice = presentation.mediaCall?.state?.messagesEnabled?.sendPaidMessagesStars
        let topStarPeers: [PeerId?] = (presentation.mediaCall?.messages?.topStars ?? []).map { $0.peerId }

        let result = session.update(state: state, myPeerId: myPeerId, minimumPrice: minimumPrice, topStarPeers: topStarPeers, now: context.timestamp, animated: animated)

        if !result.isInitial, !result.reactions.isEmpty {
            session.spawn(reactions: result.reactions, height: frame.height)
        }

        rows = result.rows
        fixedRows = result.fixed
        push(animated: animated)

        if result.scrollsToBottom {
            scrollToBottom(animated: animated)
        }

        updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
    }

    private func scrollToBottom(animated: Bool) {
        guard let loom = screen?.view, let list = loom.element(id: "ssm.scroll") else { return }
        loom.scroll(list, toOffset: list.maxScrollOffset, animated: animated)
    }

    private func push(animated: Bool) {
        guard let screen, let session else { return }
        let size = frame.size
        let listHeight = max(0, size.height - 5)
        let gradientHeight: CGFloat = 35
        let bottomHiddenOffset: CGFloat = fixedRows.isEmpty ? 0 : 15
        let h = max(1, listHeight)
        let fields: [String: Value] = [
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "rows": .list(rows),
            "fixed": .list(fixedRows),
            "bubbles": .list(session.bubbleValues),
            "hidden": .bool(lastHideMessageId != nil),
            "stops": .list([.double(0), .double(Double(gradientHeight / h)), .double(Double((h - gradientHeight - bottomHiddenOffset) / h)), .double(1)]),
            "endColor": .string(fixedRows.isEmpty ? "#000000FF" : "#00000000"),
        ]
        let content: Value = .record(LoomRecord(fields))
        guard content != pushed else { return }
        pushed = content
        var update = fields
        update["animated"] = .bool(animated)
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        _ = screen.handle("update", [.record(LoomRecord(update))])
        screen.view.updateNow()
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let screen {
            transition.updateFrame(view: screen.view, frame: size.bounds)
        }
        push(animated: transition.isAnimated)
    }
}
