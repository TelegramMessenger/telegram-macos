import Foundation
import TelegramCore
import TelegramUtils
import LoomCore
import LoomUI
import TelegramTheme
import HostedRows
import PlatformServices; import FoundationUtils

struct ChatLoomDrawnSticker {
    enum Kind: Equatable {
        case sticker
        case dice
        case bigEmoji
    }

    enum Slot: Equatable {
        case body
        case pill
        case box(Int)
    }

    struct Part {
        let suffix: String
        let text: ChatLoomTextBubble.Text
        let slot: Slot
    }

    static let mediaSourcePrefix = "chatsticker:"
    static let pillPrefix = "sp"
    static let accessoryPadding: CGFloat = 10

    let content: CGRect
    var pill: ChatLoomVisualBubble.Pill?
    var parts: [Part] = []
    var marks: [ChatLoomTextBubble.Check] = []
    var boxes: [ChatLoomTextBubble.Box] = []
    var background: PlatformColor?
    var chrome: ChatLoomDrawnRowChrome?
    var texts: [ChatLoomDrawnText] = []
    var insertAnchor: CGFloat = 0.5
    var animatesInsert = false
    var regions: [(region: ChatLoomTextBubble.Region, frame: CGRect)] = []
    var families: ChatLoomBubbleFamilies = []

    var hostsMedia: Bool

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

    static func embeddedLayout(_ text: ChatDrawnSelectableText, drawingSize: CGSize, paletteIdentity: Int) -> LoomHostTextLayout? {
        switch ChatDrawnTextKind(text) {
        case let .label(label):
            guard label.selectedRange.range.location == NSNotFound else { return nil }
            return ChatLoomPreparedText(label).hostLayout(drawingSize: drawingSize, drawsEmoji: label.isBigEmoji)?.withPaletteIdentity(paletteIdentity)
        case let .hosted(hosted):
            return hosted.hostLayout(paletteIdentity: paletteIdentity, links: [])
        }
    }

    private static let boxShape = LoomShape.of(sorted: ["c", "h", "parts", "r", "w", "x", "y"])
    private static let pillShape = LoomShape.of(sorted: [
        "blur", "h", "id", "marks", "ox", "oy", "parts", "r", "w", "wh", "ww", "x", "y"
    ])
    private static let rowShape = LoomShape.of(sorted: [
        "ax", "bg", "body", "boxes", "bx", "by", "chrome", "ia", "media", "pill", "sticker", "still", "sx"
    ])

    func admit(key: Int, prefix: String, palette: Int, registry: LoomHostText, images: ChatLoomBubbleImages,
               remainingEntries: Int, remainingCost: Int, observeAdmission: ((Int) -> Void)?, staticItem: ChatCompactStickerItem? = nil) -> ChatLoomTextBubble.Admission {
        let textUse = families.intersection([.links, .entities, .richText])
        var links: [String: ChatLoomTextBubble.Link] = [:]
        let batch = parts.compactMap { part -> (id: String, layout: LoomHostTextLayout)? in
            let id = "\(prefix).\(part.suffix)"
            if part.slot == .body {
                return Self.embeddedLayout(part.text.layout, drawingSize: part.text.drawingSize, paletteIdentity: palette).map { (id: id, layout: $0) }
            }
            guard let layout = ChatLoomTextBubble.hostLayout(for: part.text, id: id, palette: palette, families: textUse,
                                                        links: &links) else { return nil }
            return (id: id, layout: layout)
        }
        guard batch.count == parts.count else { return .unsupported }
        return ChatLoomAdmittedTexts.withAdmission(batch, in: registry, images: images, remainingEntries: remainingEntries,
                                                    remainingCost: remainingCost, observeAdmission: observeAdmission) { admitted in
            guard let names = images.admit(marks.map(\.image)) else { return .imagesRejected }
            guard let attachedChrome = ChatLoomDrawnRowChrome.admitAttachment(chrome, key: key, prefix: prefix, palette: palette,
                                                                             images: images, body: admitted, links: &links) else { return .unsupported }

            guard let spans = admitted.makeSpans() else { return .generationRejected }
            let origin = content.origin

            var pillParts: [Value] = []
            var boxParts = [[Value]](repeating: [], count: boxes.count)
            var body: Value = .null
            var bodyOrigin = CGPoint.zero
            for (index, part) in parts.enumerated() {
                let point = part.text.origin
                switch part.slot {
                case .body:
                    body = spans[index]
                    bodyOrigin = point
                case .pill:
                    pillParts.append(ChatLoomDrawnRecord.part(spans[index], origin: CGPoint(x: point.x - origin.x, y: point.y - origin.y)))
                case let .box(box):
                    boxParts[box].append(ChatLoomDrawnRecord.part(spans[index], origin: point))
                }
            }

            let pillMarks = zip(marks, names).map { check, name in
                ChatLoomDrawnRecord.mark(name, frame: check.frame.offsetBy(dx: -origin.x, dy: -origin.y))
            }
            let boxValues: [Value] = zip(boxes, boxParts).map { box, parts in
                .record(LoomRecord(shape: Self.boxShape, values: [
                    ChatLoomDrawnRecord.color(box.color), ChatLoomDrawnRecord.number(box.frame.height), .list(parts),
                    ChatLoomDrawnRecord.number(box.radius), ChatLoomDrawnRecord.number(box.frame.width),
                    ChatLoomDrawnRecord.number(box.frame.minX), ChatLoomDrawnRecord.number(box.frame.minY)
                ]))
            }

            var media: [Value] = []
            var still: Value = .null
            if let item = staticItem, let file = item.staticSticker {
                let raw = file.dimensions?.size
                let size = (raw.flatMap { $0.width > 0 && $0.height > 0 ? $0.aspectFitted(content.size) : nil }) ?? content.size
                if let artwork = ChatLoomDrawnInlineEmoji.bundleArtwork(file, side: max(size.width, size.height), template: false),
                   let name = images.admit([artwork])?.first {
                    still = ChatLoomDrawnRecord.media(name, frame: content.roundedCenter(size))
                } else {
                    guard let name = images.sticker(file, account: item.context.account, size: size, message: item.message) else { return .imagesRejected }
                    still = ChatLoomDrawnRecord.media(name, frame: content.roundedCenter(size))
                }
            } else if hostsMedia, let item = staticItem, let file = item.media as? TelegramMediaFile {
                guard let source = images.stickerSource(EmojiFrameEntry(file: file)) else { return .imagesRejected }
                let rect = EmojiFrames.fitRect(for: file, in: content)
                var fields: LoomRecord = ["s": .string(source), "mirror": .bool(item.parameters?.mirror == true)]
                if file.isCustomTemplateEmoji { fields["ink"] = .string(ChatLoomTextBubble.color(item.presentation.colors.text)) }
                fields["x"] = .double(rect.minX.rounded())
                fields["y"] = .double(rect.minY.rounded())
                fields["w"] = .double(rect.width)
                fields["h"] = .double(rect.height)
                media.append(.record(fields))
            } else if hostsMedia {
                media.append(ChatLoomDrawnRecord.media("\(Self.mediaSourcePrefix)\(key)", frame: content))
            }
            let background = ChatLoomDrawnRecord.color(self.background)

            var pillValue: Value = .null
            if let pill {
                pillValue = .record(LoomRecord(shape: Self.pillShape, values: [
                    .bool(pill.blur), ChatLoomDrawnRecord.number(pill.frame.height),
                    .string("\(Self.pillPrefix)\(key)"), .list(pillMarks),
                    ChatLoomDrawnRecord.number(content.minX), ChatLoomDrawnRecord.number(content.minY), .list(pillParts),
                    ChatLoomDrawnRecord.number(pill.frame.height / 2), ChatLoomDrawnRecord.number(pill.frame.width),
                    ChatLoomDrawnRecord.number(content.height), ChatLoomDrawnRecord.number(content.width),
                    ChatLoomDrawnRecord.number(pill.frame.minX), ChatLoomDrawnRecord.number(pill.frame.minY)
                ]))
            }

            let value = Value.record(LoomRecord(shape: Self.rowShape, values: [
                ChatLoomDrawnRecord.number(insertAnchor), background, body, .list(boxValues),
                ChatLoomDrawnRecord.number(bodyOrigin.x), ChatLoomDrawnRecord.number(bodyOrigin.y),
                attachedChrome.value, .bool(animatesInsert), .list(media), pillValue, .bool(true), still, .double(0)
            ]))
            var registered = admitted.registered(value, chrome: attachedChrome, links: links, regions: regions, families: families)
            registered.texts = texts
            return .registered(registered)
        }
    }

    static func hostsLayer(_ source: String) -> Bool {
        source.hasPrefix(mediaSourcePrefix)
    }

    static func hostedLayer(owner: ChatLoomDrawnRows, source: String) -> LoomHostedLayer? {
        guard source.hasPrefix(mediaSourcePrefix), let key = Int(source.dropFirst(mediaSourcePrefix.count)),
              let families = owner.registration(for: key)?.families, !families.isDisjoint(with: [.stickers, .dice, .bigEmoji]),
              let item = owner.rowItem?(key) as? ChatCompactStickerItem, item.drawnStickerPlays else { return nil }
        return ChatLoomDrawnStickerPlayer(owner: owner, key: key)
    }

    init(kind: Kind, content: CGRect) {
        self.content = content
        self.hostsMedia = kind != .bigEmoji
    }
}
