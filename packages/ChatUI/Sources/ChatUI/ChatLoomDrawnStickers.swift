import Cocoa
import ChatHistoryModel
import ColorPalette
import CoreText
import InlineStickerLayer
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

struct ChatLoomDrawnSticker {
    enum Kind: Equatable {
        case sticker
        case dice
        case bigEmoji
    }

    enum Slot: Equatable {
        case row
        case rowUnder
        case pill
        case box(Int)
        case via(Int)
    }

    struct Inner {
        let frame: CGRect
        let color: NSColor
    }

    struct Embed {
        let suffix: String
        let frame: CGRect
        var slot: Slot = .row
    }

    struct Shimmer {
        let frame: CGRect
        let mask: CGImage
    }

    struct Thumbnail {
        let name: String
        let frame: CGRect
        let radius: CGFloat
        let resource: ChatLoomImageResource
    }

    struct Box {
        let frame: CGRect
        let color: NSColor
        let tint: NSColor?
        let radius: CGFloat
        var bar: ChatLoomTextBubble.Check? = nil
        var inner: Inner? = nil
        var thumbnail: Thumbnail? = nil
        var under: [Embed] = []
        var media: [Embed] = []
        var shimmer: Shimmer? = nil
    }

    struct Pill {
        let frame: CGRect
        let color: NSColor
        let blur: Bool
    }

    struct Part {
        let suffix: String
        let text: ChatLoomTextBubble.Text
        let slot: Slot
        var bigEmoji = false
        var embedded = false
    }

    struct Mark {
        let check: ChatLoomTextBubble.Check
        let slot: Slot
    }

    static let mediaSourcePrefix = "chatsticker:"
    static let emojiSourcePrefix = "chatemoji:"
    static let patternSourcePrefix = "chatreplypattern:"
    static let starsSourcePrefix = "chatreplystars:"
    static let pillPrefix = "sp"
    static let bigEmojiLineShift: CGFloat = -4
    static let accessoryPadding: CGFloat = 10
    static let thumbnailSize = CGSize(width: 30, height: 30)
    static let embeddedKeys: Set<String> = [TextInputAttributes.embedded.rawValue, TextInputAttributes.customEmoji.rawValue]
    static let shimmerBase = NSColor(rgb: 0x748391, alpha: 0.2)
    static let shimmerShine = NSColor(rgb: 0x748391, alpha: 0.35)

    let kind: Kind
    let content: CGRect
    var pill: Pill?
    var shift: CGFloat = 0
    var parts: [Part] = []
    var marks: [Mark] = []
    var boxes: [Box] = []
    var emoji: [Embed] = []
    var reactions: CGRect?
    var background: NSColor?
    var chrome: ChatLoomDrawnRowChrome?
    var texts: [ChatLoomDrawnText] = []
    var insertAnchor: CGFloat = 0.5
    var animatesInsert = false
    var regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = []
    var families: ChatLoomBubbleFamilies = []

    var hostsMedia: Bool { kind != .bigEmoji }

    static func candidate(_ row: HostedRowItem) -> Bool {
        row is ChatCompactStickerItem
    }

    static func family(_ kind: Kind) -> ChatLoomBubbleFamilies {
        switch kind {
        case .sticker: return .stickers
        case .dice: return .dice
        case .bigEmoji: return .bigEmoji
        }
    }

    static func centered(_ size: CGSize, in box: CGSize) -> CGPoint {
        CGPoint(x: round((box.width - size.width) / 2), y: round((box.height - size.height) / 2))
    }

    static func embeddedPlain(_ layout: TextViewLayout) -> Bool {
        guard layout.maskBlockImage.1 == nil, layout.blockQuotes.isEmpty, layout.cutout?.topRight == nil,
              layout.maxGlyphDrawCount == nil, layout.selectedRange.range.location == NSNotFound, layout.additionalSelections.isEmpty,
              !layout.lines.isEmpty, !layout.hasSpoilerRanges, !layout.hasHexColorMarks, layout.linkStrokeFills.isEmpty,
              !layout.lines.contains(where: { !$0.strikethroughFills.isEmpty || !$0.underlineFills.isEmpty }) else { return false }
        for item in layout.embeddedItems {
            guard let sticker = item.value as? InlineStickerItem, case .attribute = sticker.source else { return false }
        }
        var plain = true
        let string = layout.attributedString
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
            if attributes.keys.contains(where: { !ChatLoomTextBubble.AttributeKeys.base.contains($0.rawValue) && !embeddedKeys.contains($0.rawValue) }) {
                plain = false
                stop.pointee = true
            }
        }
        return plain
    }

    static func bigEmojiPlain(_ layout: TextViewLayout) -> Bool {
        layout.isBigEmoji && !layout.hasBlock && layout.cutout == nil
            && (layout.embeddedItems.isEmpty || ChatLayerInlineEmoji.supports(layout)) && embeddedPlain(layout)
    }

    static func embeddedLayout(_ layout: TextViewLayout, drawingSize: CGSize, paletteIdentity: Int) -> LoomHostTextLayout? {
        guard embeddedPlain(layout), ChatLoomDrawnRecord.validRect(CGRect(origin: .zero, size: drawingSize)),
              ChatLoomDrawnRecord.validRect(CGRect(origin: .zero, size: layout.layoutSize)),
              let lineHeight = layout.lines.first?.frame.height, lineHeight.isFinite, lineHeight > 0 else { return nil }
        let shift = layout.isBigEmoji ? bigEmojiLineShift : 0
        let start = CGRect(origin: .zero, size: drawingSize).focus(layout.layoutSize).origin
        let origins = layout.lines.map { line in
            let pen = layout.penFlush == 0.5 && line.penFlush != 0.5
                ? start.x : CGFloat(CTLineGetPenOffsetForFlush(line.line, line.penFlush, Double(drawingSize.width)))
            return CGPoint(x: pen + line.frame.minX, y: start.y + line.frame.minY + shift)
        }
        guard origins.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        return LoomHostTextLayout(lines: layout.lines.map(\.line), origins: origins, size: layout.layoutSize,
                                  lineHeight: lineHeight, string: layout.attributedString, paletteIdentity: paletteIdentity,
                                  supported: true, links: [], fills: [], backgroundFills: [],
                                  vouchedKeys: embeddedKeys, emojis: layout.isBigEmoji ? ChatLoomDrawnHostText.emojis(layout, fold: nil) : [])
    }

    static func bigEmojiLayout(_ layout: TextViewLayout, drawingSize: CGSize, paletteIdentity: Int) -> LoomHostTextLayout? {
        bigEmojiPlain(layout) ? embeddedLayout(layout, drawingSize: drawingSize, paletteIdentity: paletteIdentity) : nil
    }

    private static var shimmerMasks: [ObjectIdentifier: (block: CGImage, mask: CGImage)] = [:]
    static let shimmerMaskLimit = 64

    static func shimmerMask(_ block: CGImage) -> CGImage? {
        let id = ObjectIdentifier(block)
        if let cached = shimmerMasks[id], cached.block === block { return cached.mask }
        let size = block.backingSize
        guard ChatLoomDrawnRecord.validRect(CGRect(origin: .zero, size: size)) else { return nil }
        let flipped = generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(block, in: size.bounds)
        }, scale: CGFloat(block.width) / max(1, size.width))
        guard let flipped else { return nil }
        if shimmerMasks.count >= shimmerMaskLimit { shimmerMasks.removeAll(keepingCapacity: true) }
        shimmerMasks[id] = (block, flipped)
        return flipped
    }

    private static let thumbShape = LoomShape.of(sorted: ["h", "n", "r", "w", "x", "y"])
    private static let shimmerShape = LoomShape.of(sorted: ["a", "b", "h", "n", "w", "x", "y"])
    private static let boxShape = LoomShape.of(sorted: [
        "bh", "bi", "bw", "bx", "by", "c", "h", "ic", "ih", "ir", "iw", "ix", "iy",
        "marks", "media", "o", "parts", "r", "sh", "thumbs", "under", "vt", "w", "x", "y"
    ])
    private static let pillShape = LoomShape.of(sorted: [
        "blur", "c", "h", "id", "marks", "nat", "ox", "oy", "parts", "r", "w", "wh", "ww", "x", "y"
    ])
    private static let rowShape = LoomShape.of(sorted: [
        "ax", "bg", "body", "boxes", "bx", "by", "chrome", "emoji", "ia",
        "marks", "media", "parts", "pill", "sticker", "still", "sx", "under"
    ])

    func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages,
               remainingEntries: Int, remainingCost: Int, observeAdmission: ((Int) -> Void)?, staticItem: ChatCompactStickerItem? = nil) -> ChatLoomTextBubble.Admission {
        let textUse = families.intersection([.links, .entities, .richText])
        var links: [String: ChatLoomTextBubble.Link] = [:]
        let batch = parts.compactMap { part -> (id: String, layout: LoomHostTextLayout)? in
            let id = "\(prefix).\(part.suffix)"
            if part.bigEmoji {
                return Self.bigEmojiLayout(part.text.layout, drawingSize: part.text.drawingSize, paletteIdentity: palette).map { (id: id, layout: $0) }
            }
            if part.embedded {
                return part.text.legacy.flatMap { Self.embeddedLayout($0, drawingSize: part.text.drawingSize, paletteIdentity: palette) }.map { (id: id, layout: $0) }
            }
            let table: (ranges: [(range: NSRange, target: String)], values: [String: ChatLoomTextBubble.Link])
            if textUse.contains(.links) {
                table = ChatLoomTextBubble.links(part.text.layout, prefix: id)
            } else {
                table = ([], [:])
            }
            guard let layout = ChatLoomTextBubble.hostLayout(part.text.layout, drawingSize: part.text.drawingSize, paletteIdentity: palette,
                                                             families: textUse, links: table.ranges) else { return nil }
            links.merge(table.values) { current, _ in current }
            return (id: id, layout: layout)
        }
        guard batch.count == parts.count else { return .unsupported }
        let admitted: ChatLoomAdmittedTexts
        switch ChatLoomAdmittedTexts.admit(batch, in: registry, remainingEntries: remainingEntries, remainingCost: remainingCost,
                                           observeAdmission: observeAdmission) {
        case let .success(result): admitted = result
        case let .failure(failure): return failure.admission
        }
        var committed = false
        defer {
            if !committed { admitted.unregister(from: registry) }
        }
        let cost = admitted.cost

        var pictures: [CGImage] = marks.map(\.check.image)
        let barIndices = boxes.map { box in box.bar.map { bar -> Int in pictures.append(bar.image); return pictures.count - 1 } }
        let shimmerIndices = boxes.map { box in box.shimmer.map { shimmer -> Int in pictures.append(shimmer.mask); return pictures.count - 1 } }
        guard let names = images.admit(pictures) else { return .imagesRejected }
        for box in boxes {
            if let thumbnail = box.thumbnail { _ = images.request(name: thumbnail.name, resource: thumbnail.resource) }
        }
        var chromeValue: Value = .null
        var chromeRegistrations: [ChatLoomTextBubble.Registration] = []
        var chromeCost = 0
        if let chrome {
            guard let admittedChrome = chrome.admit(key: key, prefix: "\(prefix).c", palette: palette, registry: registry, images: images,
                                                    remainingEntries: remainingEntries - batch.count, remainingCost: remainingCost - cost) else { return .unsupported }
            chromeValue = admittedChrome.value
            chromeRegistrations = admittedChrome.registrations
            chromeCost = admittedChrome.cost
            links.merge(admittedChrome.links) { current, _ in current }
        }

        guard let spans = admitted.makeSpans() else { return .generationRejected }
        let registrations = admitted.registrations(appending: chromeRegistrations)
        let origin = content.origin

        var rowParts: [Value] = []
        var pillParts: [Value] = []
        var boxParts = [[Value]](repeating: [], count: boxes.count)
        var viaParts = [[Value]](repeating: [], count: boxes.count)
        var body: Value = .null
        var bodyOrigin = CGPoint.zero
        for (index, part) in parts.enumerated() {
            let point = part.text.origin
            if part.bigEmoji {
                body = spans[index]
                bodyOrigin = point
                continue
            }
            switch part.slot {
            case .row, .rowUnder:
                rowParts.append(ChatLoomDrawnRecord.part(spans[index], origin: point))
            case .pill:
                pillParts.append(ChatLoomDrawnRecord.part(spans[index], origin: CGPoint(x: point.x - origin.x, y: point.y - origin.y)))
            case let .box(box):
                boxParts[box].append(ChatLoomDrawnRecord.part(spans[index], origin: point))
            case let .via(box):
                viaParts[box].append(ChatLoomDrawnRecord.part(spans[index], origin: point))
            }
        }

        var rowMarks: [Value] = []
        var underMarks: [Value] = []
        var pillMarks: [Value] = []
        var boxMarks = [[Value]](repeating: [], count: boxes.count)
        for (index, mark) in marks.enumerated() {
            var frame = mark.check.frame
            if case .pill = mark.slot { frame = frame.offsetBy(dx: -origin.x, dy: -origin.y) }
            let value = ChatLoomDrawnRecord.mark(names[index], frame: frame)
            switch mark.slot {
            case .row: rowMarks.append(value)
            case .rowUnder: underMarks.append(value)
            case .pill: pillMarks.append(value)
            case let .box(box), let .via(box): boxMarks[box].append(value)
            }
        }

        var boxValues: [Value] = []
        for (index, box) in boxes.enumerated() {
            let bar: CGRect = box.bar?.frame ?? .zero
            let inner: CGRect = box.inner?.frame ?? .zero
            let barName: Value = barIndices[index].map { .string(names[$0]) } ?? .null
            let innerColor = ChatLoomDrawnRecord.color(box.inner?.color)
            let tint = ChatLoomDrawnRecord.color(box.tint)
            var thumbs: [Value] = []
            if let thumbnail = box.thumbnail {
                let frame = thumbnail.frame
                thumbs.append(.record(LoomRecord(shape: Self.thumbShape, values: [
                    ChatLoomDrawnRecord.number(frame.height), .string(thumbnail.name), ChatLoomDrawnRecord.number(thumbnail.radius),
                    ChatLoomDrawnRecord.number(frame.width), ChatLoomDrawnRecord.number(frame.minX), ChatLoomDrawnRecord.number(frame.minY)
                ])))
            }
            let under: [Value] = box.under.map { ChatLoomDrawnRecord.media("\(Self.starsSourcePrefix)\(key)", frame: $0.frame) }
            var media: [Value] = box.media.map { embed in
                embed.suffix.isEmpty ? ChatLoomDrawnRecord.media("\(Self.patternSourcePrefix)\(key)", frame: embed.frame)
                    : ChatLoomDrawnRecord.media("\(Self.emojiSourcePrefix)\(key):\(embed.suffix)", frame: embed.frame)
            }
            for embed in emoji {
                switch embed.slot {
                case let .box(owner), let .via(owner):
                    guard owner == index else { continue }
                default:
                    continue
                }
                media.append(ChatLoomDrawnRecord.media("\(Self.emojiSourcePrefix)\(key):\(embed.suffix)", frame: embed.frame))
            }
            var shimmers: [Value] = []
            if let shimmer = box.shimmer, let maskIndex = shimmerIndices[index] {
                let frame = shimmer.frame
                shimmers.append(.record(LoomRecord(shape: Self.shimmerShape, values: [
                    ChatLoomDrawnRecord.color(Self.shimmerBase), ChatLoomDrawnRecord.color(Self.shimmerShine),
                    ChatLoomDrawnRecord.number(frame.height), .string(names[maskIndex]), ChatLoomDrawnRecord.number(frame.width),
                    ChatLoomDrawnRecord.number(frame.minX), ChatLoomDrawnRecord.number(frame.minY)
                ])))
            }
            boxValues.append(.record(LoomRecord(shape: Self.boxShape, values: [
                ChatLoomDrawnRecord.number(bar.height), barName, ChatLoomDrawnRecord.number(bar.width),
                ChatLoomDrawnRecord.number(bar.minX), ChatLoomDrawnRecord.number(bar.minY), ChatLoomDrawnRecord.color(box.color),
                ChatLoomDrawnRecord.number(box.frame.height), innerColor,
                ChatLoomDrawnRecord.number(inner.height), ChatLoomDrawnRecord.number(box.radius), ChatLoomDrawnRecord.number(inner.width),
                ChatLoomDrawnRecord.number(inner.minX), ChatLoomDrawnRecord.number(inner.minY),
                .list(boxMarks[index]), .list(media), tint, .list(boxParts[index]),
                ChatLoomDrawnRecord.number(box.radius), .list(shimmers), .list(thumbs), .list(under), .list(viaParts[index]),
                ChatLoomDrawnRecord.number(box.frame.width), ChatLoomDrawnRecord.number(box.frame.minX), ChatLoomDrawnRecord.number(box.frame.minY)
            ])))
        }

        var media: [Value] = []
        var still: Value = .null
        if let item = staticItem, let file = item.staticSticker {
            let raw = file.dimensions?.size
            let size = (raw.flatMap { $0.width > 0 && $0.height > 0 ? $0.aspectFitted(content.size) : nil }) ?? content.size
            let frame = CGRect(x: content.minX + round((content.width - size.width) / 2),
                               y: content.minY + round((content.height - size.height) / 2), width: size.width, height: size.height)
            guard let name = images.sticker(file, account: item.context.account, size: size, message: item.message) else { return .imagesRejected }
            still = ChatLoomDrawnRecord.media(name, frame: frame)
        } else if hostsMedia {
            media.append(ChatLoomDrawnRecord.media("\(Self.mediaSourcePrefix)\(key)", frame: content))
        }
        var emojiValues: [Value] = []
        for embed in emoji {
            switch embed.slot {
            case .box, .via, .pill:
                continue
            case .row, .rowUnder:
                emojiValues.append(ChatLoomDrawnRecord.media("\(Self.emojiSourcePrefix)\(key):\(embed.suffix)", frame: embed.frame))
            }
        }
        let background = ChatLoomDrawnRecord.color(self.background)

        var pillValue: Value = .null
        let hostsNativeMedia = !media.isEmpty
        if let pill {
            pillValue = .record(LoomRecord(shape: Self.pillShape, values: [
                .bool(pill.blur), ChatLoomDrawnRecord.color(pill.color), ChatLoomDrawnRecord.number(pill.frame.height),
                .string("\(Self.pillPrefix)\(key)"), .list(pillMarks), .bool(hostsNativeMedia),
                ChatLoomDrawnRecord.number(content.minX), ChatLoomDrawnRecord.number(content.minY), .list(pillParts),
                ChatLoomDrawnRecord.number(pill.frame.height / 2), ChatLoomDrawnRecord.number(pill.frame.width),
                ChatLoomDrawnRecord.number(content.height), ChatLoomDrawnRecord.number(content.width),
                ChatLoomDrawnRecord.number(pill.frame.minX), ChatLoomDrawnRecord.number(pill.frame.minY)
            ]))
        }

        let value = Value.record(LoomRecord(shape: Self.rowShape, values: [
            ChatLoomDrawnRecord.number(insertAnchor), background, body, .list(boxValues),
            ChatLoomDrawnRecord.number(bodyOrigin.x), ChatLoomDrawnRecord.number(bodyOrigin.y),
            chromeValue, .list(emojiValues), .bool(animatesInsert), .list(rowMarks), .list(media),
            .list(rowParts), pillValue, .bool(true), still, ChatLoomDrawnRecord.number(shift), .list(underMarks)
        ]))
        committed = true
        var registered = ChatLoomTextBubble.Registered(verificationSnapshot: nil, value: value, registrations: registrations, cost: cost + chromeCost,
                                                       links: links, regions: regions, families: families)
        registered.texts = texts
        return .registered(registered)
    }

    static func mediaControl(owner: ChatLoomDrawnRows, source: String) -> LoomNativeControl? {
        func key(_ prefix: String) -> (key: Int, rest: String)? {
            guard source.hasPrefix(prefix) else { return nil }
            let tail = source.dropFirst(prefix.count)
            let pieces = tail.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard let first = pieces.first, let key = Int(first),
                  let families = owner.registration(for: key)?.families,
                  !families.isDisjoint(with: [.stickers, .dice, .bigEmoji]) else { return nil }
            return (key, pieces.count > 1 ? String(pieces[1]) : "")
        }
        if let found = key(mediaSourcePrefix) {
            return ChatLoomStickerMediaControl(owner: owner, key: found.key)
        }
        return nil
    }
}

final class ChatLoomStickerHostView: View {
    private let overlay = CALayer()
    private weak var mounted: CALayer?
    private weak var home: CALayer?
    private(set) var content: ChatMediaContentView?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        overlay.anchorPoint = .zero
        overlay.masksToBounds = false
        overlay.zPosition = 1000
        overlay.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "sublayers": NSNull()]
        layer?.addSublayer(overlay)
        syncOverlay()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncOverlay()
    }

    override func layout() {
        super.layout()
        syncOverlay()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let content, !content.isHidden else { return nil }
        let local = convert(point, from: superview)
        return content.frame.contains(local) ? super.hitTest(point) : nil
    }

    func setContent(_ view: ChatMediaContentView?) {
        if let content, content !== view {
            content.removeFromSuperview()
        }
        content = view
        if let view, view.superview !== self {
            addSubview(view)
        }
    }

    func mount(_ paint: CALayer?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let mounted, mounted !== paint { release() }
        guard let paint, let own = layer else { return }
        if paint.superlayer !== overlay {
            home = paint.superlayer
            overlay.addSublayer(paint)
        }
        if overlay.superlayer !== own { own.addSublayer(overlay) }
        mounted = paint
        syncOverlay()
    }

    private func release() {
        guard let current = mounted else { return }
        mounted = nil
        home = nil
        if current.superlayer === overlay { current.removeFromSuperlayer() }
    }

    func restore() {
        guard let current = mounted else { return }
        mounted = nil
        if current.superlayer === overlay {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let home { home.addSublayer(current) } else { current.removeFromSuperlayer() }
            CATransaction.commit()
        }
    }

    private func syncOverlay() {
        let origin = mounted?.frame.origin ?? .zero
        let bounds = CGRect(origin: origin, size: self.bounds.size)
        if overlay.bounds != bounds { overlay.bounds = bounds }
        if overlay.position != .zero { overlay.position = .zero }
    }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil {
            content?.willRemove()
            restore()
        }
        super.viewWillMove(toSuperview: newSuperview)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { restore() }
        super.viewWillMove(toWindow: newWindow)
    }
}

final class ChatLoomStickerMediaControl: LoomNativeControl {
    private weak var owner: ChatLoomDrawnRows?
    private let key: Int
    private let host: ChatLoomStickerHostView
    private weak var shown: (any ChatHistoryStickerMediaRow)?
    private var shownSize: CGSize?

    init?(owner: ChatLoomDrawnRows, key: Int) {
        guard let item = owner.rowItem?(key) as? ChatHistoryStickerMediaRow, item.stickerContentType != nil else { return nil }
        self.owner = owner
        self.key = key
        self.host = ChatLoomStickerHostView(frame: NSRect(origin: .zero, size: item.stickerContentSize))
        apply(item, animated: false)
    }

    var view: NSView { host }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if let item = owner?.rowItem?(key) as? ChatHistoryStickerMediaRow,
           item !== shown || shownSize != item.stickerContentSize {
            apply(item, animated: animated)
        }
    }

    private func apply(_ item: any ChatHistoryStickerMediaRow, animated: Bool) {
        guard let type = item.stickerContentType else { return }
        let size = item.stickerContentSize
        let content: ChatMediaContentView
        if let current = host.content, current.isKind(of: type), current.parent?.stableId == item.message?.stableId {
            content = current
        } else {
            content = type.init(frame: size.bounds)
            host.setContent(content)
        }
        item.updateContent(content, animated: animated)
        content.frame = size.bounds
        content.updateLayout(size: size, transition: .immediate)
        shown = item
        shownSize = size
        owner?.stickerContents.setObject(content, forKey: NSNumber(value: key))
    }
}
