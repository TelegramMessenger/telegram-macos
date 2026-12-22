import Cocoa
import CoreText
import LoomAppKit; import Colors; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import Strings
import InlineStickerLayer
import InputDataUI
import InputTextView
import InputView
import LoomCore
import LoomUI

struct StoryLiveStreamStarConfig {
    let period: Int
    let length: Int
    let emojis: Int

    static let tiers: [(minimum: Int64, config: Self)] = [
        (10_000, .init(period: 3600, length: 400, emojis: 20)),
        (2_000, .init(period: 1800, length: 280, emojis: 10)),
        (500, .init(period: 900, length: 200, emojis: 7)),
        (250, .init(period: 600, length: 150, emojis: 4)),
        (100, .init(period: 300, length: 110, emojis: 3)),
        (50, .init(period: 120, length: 80, emojis: 2)),
        (10, .init(period: 60, length: 60, emojis: 1)),
    ]
    static let fallback = Self(period: 30, length: 30, emojis: 0)
}

func getEffectiveStarConfig(for value: Int64) -> StoryLiveStreamStarConfig {
    StoryLiveStreamStarConfig.tiers.first { value >= $0.minimum }?.config ?? .fallback
}

struct StoryStreamCaption {
    let layout: LoomHostTextLayout?
    var size: CGSize { layout?.size ?? .zero }

    init(_ text: String, font: NSFont, color: NSColor) {
        layout = LoomCoreTextBackend.Label(text, font: font, color: color).layout(width: .greatestFiniteMagnitude)
    }
}

struct StoryStreamStarsText {
    enum Style {
        case amount
        case badge

        var color: NSColor { self == .amount ? .white : .white.withAlphaComponent(0.6) }
        var iconOffset: CGPoint { self == .amount ? CGPoint(x: -1, y: 0) : CGPoint(x: 0, y: 1) }
    }

    let layout: LoomHostTextLayout
    let iconFrame: CGRect
    let style: Style

    init?(amount: Int64, style: Style) {
        let title = style == .amount ? String(amount) : amount.prettyNumber
        let label = LoomCoreTextBackend.Label(spans: [
            .init(clown, font: .normal(.text), color: .clear),
            .init(title, font: .normal(style == .amount ? .text : .small), color: style.color),
        ])
        guard let shaped = label.layout(width: .greatestFiniteMagnitude, lineLimit: 1), let line = shaped.lines.first,
              let layout = label.hostLayout(lines: shaped.lines, origins: shaped.origins.map {
                  CGPoint(x: $0.x + (style == .amount ? CTLineGetPenOffsetForFlush(line, 0.5, Double(shaped.size.width)) : 0), y: $0.y)
              }, size: shaped.size, lineHeight: shaped.lineHeight, paletteIdentity: 0),
              let iconFrame = layout.embeddedRect(for: NSRange(location: 0, length: clown.utf16.count)) else { return nil }
        self.layout = layout
        self.iconFrame = iconFrame.offsetBy(dx: style.iconOffset.x, dy: style.iconOffset.y)
        self.style = style
    }
}

struct StoryStreamBodyText {
    static let rasterOutset = CGSize(width: 2, height: 3)

    let layout: LoomHostTextLayout

    init?(content: LoomCaptionContent, width: CGFloat, cutout: CGSize?, emojiIdentifier: ((Int, InlineStickerItem, NSColor) -> String?)? = nil) {
        let defaultFont = NSFont.normal(.text)
        let blockInputs = zip(content.quotes, content.blockData).map { range, data in
            let headerSize = data.header.map { header in
                CGSize(width: header.label.layout(width: .greatestFiniteMagnitude, lineLimit: 1)?.size.width ?? header.size.width, height: 20)
            } ?? .zero
            return TextSystem.AttributedParagraphBlock(range: range, padding: data.space, trailingInset: 20, headerSize: headerSize)
        }
        let shape = TextSystem.shapeAttributedParagraph(content.shaped, width: width, blocks: blockInputs, defaultFont: defaultFont, topLeadingCutout: cutout)
        let blocks = shape.blocks.map { (frame: $0.frame, data: content.blockData[$0.index]) }
        let placements = shape.lines.map { line in
            let penOffset = CTLineGetPenOffsetForFlush(line.line, line.flush, Double(shape.size.width))
            let rtlInset: CGFloat = line.flush == 1 && blocks.contains(where: { $0.frame.contains(line.frame.origin) }) ? 28 : 0
            let origin = CGPoint(x: line.frame.minX + penOffset - rtlInset, y: line.frame.minY)
            return (origin: origin, attachmentOffset: rtlInset)
        }
        let origins = placements.map(\.origin)
        let lineFills = content.runs.contains { $0.strikethrough || $0.underline } ? Self.ruleFills(content, shape: shape, origins: origins, defaultFont: defaultFont) : []
        let spoilerRects = content.spoilers.isEmpty ? [] : Self.spoilerRects(content.spoilers, shape: shape)
        let spoilerColor = spoilerRects.isEmpty ? nil : presentation.colors.text.withAlphaComponent(1).cgColor
        let rasterBounds = CGRect(origin: .zero, size: shape.size).insetBy(dx: -Self.rasterOutset.width, dy: -Self.rasterOutset.height)
        let spoilerMask = spoilerRects.isEmpty ? nil : CGRect(origin: .zero, size: rasterBounds.size)
        let decoration = Self.decoration(for: blocks, size: shape.size, clip: spoilerMask == nil ? nil : rasterBounds)
        let shapedLines = shape.lines.map(\.line)
        func makeLayout(emojis: [(range: NSRange, id: String, rect: CGRect)]) -> LoomHostTextLayout? {
            LoomHostTextLayout(lines: shapedLines, origins: origins, size: shape.size,
                               lineHeight: shape.lineHeight, string: content.shaped.string, paletteIdentity: 0, supported: true,
                               spoilers: spoilerRects, spoilerColor: spoilerColor,
                               emojis: emojis,
                               decoration: decoration, lineFills: lineFills, spoilerMaskBounds: spoilerMask)
        }
        guard var layout = makeLayout(emojis: []) else {
            let source = content.text as NSString
            let plain = LoomCoreTextBackend.Label(spans: content.runs.map { run in
                LoomCoreTextBackend.Label.Span(source.substring(with: run.range), font: run.font ?? defaultFont, color: run.color ?? presentation.colors.text)
            })
            guard let fallback = plain.layout(width: max(1, width), alignment: .natural) else { return nil }
            self.layout = fallback
            return
        }
        let embedded = content.marks.compactMap { mark in (mark.value as? InlineStickerItem).map { (range: mark.range, item: $0) } }
        if let emojiIdentifier, !embedded.isEmpty {
            let fallbackColor = content.runs.last?.color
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

    private static func decoration(for blocks: [(frame: CGRect, data: TextViewBlockQuoteData)], size: CGSize, clip: CGRect?) -> LoomHostTextDecoration? {
        guard !blocks.isEmpty || clip != nil else { return nil }
        let bounds = blocks.reduce(CGRect.null) { $0.union($1.frame) }
        let chrome = CaptionBlocksInk(blocks: blocks, size: size)
        return LoomHostTextDecoration(bounds: bounds.isNull ? .zero : bounds, drawsLiveWithConcealedSpoilers: !blocks.isEmpty) { context, pass, draw in
            context.saveGState()
            if pass == .full, let chrome {
                chrome.ink.draw(in: context, dirtyRect: context.boundingBoxOfClipPath, flipped: true)
            }
            if let clip {
                context.clip(to: clip)
            }
            draw()
            context.restoreGState()
        }
    }

    private static func spoilerRects(_ ranges: [NSRange], shape: TextSystem.AttributedParagraphShape) -> [(range: NSRange, rect: CGRect)] {
        shape.lines.flatMap { line in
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

    private static func ruleFills(_ content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape,
                                  origins: [CGPoint], defaultFont: NSFont) -> [[(rect: CGRect, color: CGColor)]] {
        let paragraphFont = content.runs.first?.font ?? defaultFont
        return zip(shape.lines, origins).map { line, origin -> [(rect: CGRect, color: CGColor)] in
            var strikes: [(rect: CGRect, color: CGColor)] = []
            var underlines: [(rect: CGRect, color: CGColor)] = []
            for run in content.runs where (run.strikethrough || run.underline) && !run.customEmoji {
                let range = NSIntersectionRange(run.range, line.range)
                guard range.length > 0 else { continue }
                let start = floor(CTLineGetOffsetForStringIndex(line.line, range.location, nil))
                let end = ceil(CTLineGetOffsetForStringIndex(line.line, NSMaxRange(range), nil))
                let x = origin.x + min(start, end)
                let width = abs(end - start)
                let color = (run.color ?? presentation.colors.text).cgColor
                if run.strikethrough {
                    let font = run.font ?? paragraphFont
                    let y = origin.y - CTFontGetCapHeight(font) / 2
                    strikes.append((CGRect(x: x, y: y, width: width, height: .borderSize), color))
                }
                if run.underline {
                    underlines.append((CGRect(x: x, y: origin.y + 1, width: width, height: .borderSize), color))
                }
            }
            return strikes + underlines
        }
    }
}

final class StoryStreamMessages {
    let screen: LoomEmbeddedScreen
    private let session: StoryStreamSession
    private var arguments: StoryArguments
    private let filterDisposable = MetaDisposable()

    init?(frame: CGRect, arguments: StoryArguments) {
        let context = arguments.context
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let session = StoryStreamSession(context: context)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "stories.stream.messages", bundle: .module), environment: environment, account: context as AnyObject, frame: frame, libraries: LoomLibraries([]), images: session.images.source, hostTextRegistry: session.registry) else { return nil }
        self.arguments = arguments
        self.screen = screen
        self.session = session
        screen.view.layer?.masksToBounds = false
        screen.view.passesThroughUnpainted = true
        screen.onEvent = { [weak self] name, arguments in
            self?.handle(name, arguments)
        }
        applyContentFilter()
        filterDisposable.set(presentationThemeSignal.start(next: { [weak self] _ in
            self?.applyContentFilter()
        }))
    }

    deinit {
        filterDisposable.dispose()
    }

    private func applyContentFilter() {
        let loom = screen.view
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
            if let message = session.target(id: id)?.message {
                focus(message)
            }
        default:
            break
        }
    }

    private func focus(_ message: GroupCallMessagesContext.Message) {
        guard let id = session.rowId(of: message) else { return }
        if screen.view.reveal(id: id, animated: true, flash: false) {
            _ = screen.handle("flashRow", [.string(id), .double(CACurrentMediaTime())])
        }
    }

    private func showMenu(id: String) {
        guard let target = session.target(id: id), let event = Platform.current.input.nativeEvent ?? screen.view.menuEvent else { return }
        let message = target.message
        let text = target.text
        let arguments = self.arguments
        let context = arguments.context
        let presentation = arguments.interaction.presentation
        let data: Value = .record([
            "author": message.author.map { .string($0._asPeer().displayTitle) } ?? .null,
            "hasText": .bool(!(text?.string ?? "").trimmingTrailingSpaces().isEmpty),
            "full": .bool(target.full),
            "admin": .bool(presentation.mediaCall?.state?.canManageCall == true),
            "ownStory": .bool(presentation.entryId == context.peerId),
            "account": .bool(message.author?.id == context.peerId),
            "sendAs": .bool(presentation.mediaCall?.state?.sendAs.contains { $0.peer.id == message.author?.id } == true)
        ])
        let items = LoomMenuHost.items(StoryViewerLoomMenus.name, bundle: .module, data: data, handler: "message", custom: { fields in
            guard fields["custom"]?.text == "avatar", let peer = message.author,
                  let item = AppActions.perform(.featureMakeGroupCallAvatarMenuItem, context, peer._asPeer()) ?? nil else { return [] }
            return [item]
        }) { [weak self, weak arguments] action in
            switch action.text {
            case "profile":
                if let peer = message.author { arguments?.actions?.openPeerInfo(peer.id, nil) }
            case "copy":
                if self?.screen.view.window is Window {
                    if let text, let copy = text.copy(NSRange(location: 0, length: text.length), trims: false, linkURL: LinkHooks.shared.copiedLinkURL) {
                        copyToClipboard(copy.state)
                    }
                    arguments?.actions?.notice("linkCopied")
                }
            case "delete", "deleteMine":
                arguments?.actions?.deleteMessage(message, action.text == "deleteMine")
            default:
                break
            }
        }
        if !items.isEmpty {
            LoomMenuHost.present(items, event: event, for: screen.view, presentation: darkAppearance.colors)
        }
    }

    func update(state: GroupCallMessagesContext.State, hidden: Bool, arguments: StoryArguments, animated: Bool) {
        self.arguments = arguments
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        let scroll = session.update(screen, state: state, arguments: arguments, hidden: hidden, animated: animated)
        CATransaction.commit()
        if scroll, let list = screen.view.element(id: "ssm.scroll") {
            screen.view.scroll(list, toOffset: list.maxScrollOffset, animated: animated)
        }
    }
}
