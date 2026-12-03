import AppKit
import ChatHistoryModel
import InlineStickerLayer
import InputDataUI
import InputView
import Localization
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import InlineStickers
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

enum ChatLoomDrawnReply {
    struct Presentation {
        let value: Value
        let registrations: [ChatLoomTextBubble.Registration]
        let cost: Int
        let infoFrame: CGRect?
    }

    static func admit(_ reply: ChatCompactReply, prefix: String, palette: Int, registry: LoomHostText, images store: ChatLoomBubbleImages,
                      remainingEntries: Int, remainingCost: Int) -> Presentation? {
        let frame = reply.frame
        let model = reply.model
        let colors = model.presentation.colors
        let main = ChatLoomTextBubble.color(colors.main)
        let modern = model.modelType == .modern
        let background = modern ? colors.main.withAlphaComponent(0.1) : model.presentation.background
        let scale = System.backingScale
        let barFrame = CGRect(x: 0, y: modern ? 0 : model.topOffset, width: modern ? 3 : 2, height: frame.height - (modern ? 0 : model.topOffset))
        var pictures: [(id: String, image: CGImage, frame: CGRect)] = []
        let barIsImage = model.drawLine && colors.secondary != nil
        if barIsImage, let image = ChatLoomReplyBar.image(colors: colors, size: barFrame.size, scale: scale) {
            pictures.append(("bar", image, barFrame))
        }
        if let icon = model.quoteIcon {
            let size = icon.backingSize
            pictures.append(("quote", icon, CGRect(origin: CGPoint(x: frame.width - size.width - 2, y: 2), size: size)))
        }
        let headerY = model.topOffset + 2
        let excerptY = headerY + (model.header?.layoutSize.height ?? 0)
        let pollIcon = (model as? ReplyModel)?.pollIcon
        if let pollIcon {
            let size = pollIcon.backingSize
            let y = excerptY + floorToScreenPixels(scale, ((model.message?.layoutSize.height ?? 0) - size.height) / 2) + 1
            pictures.append(("poll", pollIcon, CGRect(origin: CGPoint(x: model.leftInset + model.mediaInset, y: y), size: size)))
        }
        guard let names = store.admit(pictures.map(\.image)) else { return nil }
        var images = zip(pictures, names).map { picture, name in
            placement(picture.frame, ["id": .string(picture.id), "name": .string(name)])
        }
        let thumbnail = (model as? ReplyModel)?.thumbnail(scale: scale) ?? (model as? StoryReplyModel)?.thumbnail(scale: scale)
        if let thumbnail {
            let resource = ChatLoomImageResource(signal: thumbnail.signal, arguments: thumbnail.arguments, cached: thumbnail.cached(scale: scale),
                                                 cache: { thumbnail.cache($0, scale: scale) }, fetch: thumbnail.fetch)
            guard store.request(name: thumbnail.name, resource: resource) else { return nil }
            images.append(placement(thumbnail.frame, ["id": .string("thumbnail"), "name": .string(thumbnail.name)]))
        }
        var pattern: [Value] = []
        if let fileId = model.presentation.pattern {
            guard let name = patternImage(fileId, model: model, images: store, scale: scale) else { return nil }
            pattern = patternPlacements(name, width: frame.width, hasGift: model.presentation.giftEmojiFileId != nil)
        }
        var info: Value = .null
        var infoRegion: CGRect?
        var particle: Value = .null
        if model.isSummarize {
            let size = CGSize(width: 16, height: 16)
            let icon = TelegramThemeHooks.shared.image(.menuCocoon).precomposed(colors.main)
            let star = TelegramThemeHooks.shared.image(.starReactionParticle).precomposed()
            guard let names = store.admit([icon, star]) else { return nil }
            particle = .string(names[1])
            let infoFrame = CGRect(origin: CGPoint(x: frame.width - size.width - 4, y: (frame.height - size.height) / 2), size: size)
            info = placement(infoFrame, ["name": .string(names[0])])
            infoRegion = infoFrame.offsetBy(dx: frame.minX, dy: frame.minY)
        }

        let layouts: [(id: String, layout: TextViewLayout?, origin: CGPoint)] = [
            ("title", model.header, CGPoint(x: model.leftInset + model.mediaInset, y: headerY)),
            ("excerpt", model.message, CGPoint(x: model.leftInset + (pollIcon.map { $0.backingSize.width + 4 } ?? 0), y: excerptY))
        ]
        let text = layouts.compactMap { part -> (id: String, layout: TextViewLayout, origin: CGPoint)? in
            guard let layout = part.layout, !layout.attributedString.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return (part.id, layout, part.origin)
        }
        var batch: [(id: String, layout: LoomHostTextLayout)] = []
        for part in text {
            ChatLoomDrawnHostText.setLegacy(.init(emojiMinWidth: 0), for: part.layout)
            if let layout = ChatLoomTextBubble.hostLayout(part.layout, drawingSize: part.layout.layoutSize, paletteIdentity: palette,
                                                         families: [.links, .entities, .richText]) {
                batch.append((prefix + part.id, layout))
            }
        }
        guard case let .success(admitted) = ChatLoomAdmittedTexts.admit(batch, in: registry, remainingEntries: remainingEntries,
                                                                        remainingCost: remainingCost, requireSpanGenerations: false) else { return nil }
        let cost = admitted.cost
        let registrations = admitted.registrations
        let registeredText = Dictionary(uniqueKeysWithValues: registrations.map { ($0.id, $0.gen) })
        let textValues = text.map { part in
            let string = part.layout.attributedString.string
            let host = prefix + part.id
            let spans: Value
            if let generation = registeredText[host], let gen = Int(exactly: generation) {
                spans = LoomHostText.spans(id: host, generation: gen, text: string)
            } else {
                var emoji: [String: TextInputTextCustomEmojiAttribute] = [:]
                let parts = ChatInputAccessoryLoomContent.spans(part.layout.attributedString, emojis: &emoji)
                spans = fallbackSpans(parts, emoji: emoji, color: part.layout.attributedString.firstForegroundColor ?? colors.main)
            }
            return placement(CGRect(origin: part.origin, size: part.layout.layoutSize), [
                "id": .string(part.id), "spans": spans, "lines": .int(part.layout.lines.count)
            ])
        }

        let skeletons: [Value]
        if let loading = model as? ChatLoadingReferenceModel {
            skeletons = loading.skeletonFrames.enumerated().map { index, block in
                placement(block, ["id": .int(index)])
            }
        } else {
            skeletons = []
        }
        let gift = model.presentation.giftEmojiFileId.flatMap {
            emoji($0, color: colors.main, policy: .playCount(2))
        }
        let panel = placement(frame, [
            "background": .string(ChatLoomTextBubble.color(background)),
            "outer": .string(model.isSideAccessory ? ChatLoomTextBubble.color(model.presentation.background) : "clear"),
            "radius": .double(modern || model.isSideAccessory ? Double(CGFloat.cornerRadius) : 0),
            "main": .string(main),
            "bar": model.drawLine && !barIsImage ? placement(barFrame) : .null,
            "images": .list(images),
            "pattern": .list(pattern),
            "gift": gift.map(Value.string) ?? .null,
            "info": info,
            "particle": particle,
            "infoLabel": model.isSummarize ? .string(L.voiceOver.commonInfo) : .null,
            "text": .list(textValues),
            "loading": .list(skeletons),
            "label": .string(text.map { $0.layout.attributedString.string }.joined(separator: ". ")),
        ])
        return Presentation(value: panel, registrations: registrations, cost: cost, infoFrame: infoRegion)
    }

    private static func placement(_ frame: CGRect, _ fields: [String: Value] = [:]) -> Value {
        var record = LoomRecord(fields)
        record["x"] = .double(frame.minX)
        record["y"] = .double(frame.minY)
        record["w"] = .double(frame.width)
        record["h"] = .double(frame.height)
        return .record(record)
    }

    private static func emoji(_ fileId: Int64, color: NSColor, policy: LottiePlayPolicy) -> String? {
        ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute(.init(fileId: fileId, file: nil, emoji: ""))),
                                         textColor: color, policy: policy)
    }

    private static func fallbackSpans(_ value: Value, emoji: [String: TextInputTextCustomEmojiAttribute], color: NSColor) -> Value {
        guard !emoji.isEmpty, case let .list(spans) = value else { return value }
        return .list(spans.map { span in
            guard case var .record(record) = span, case let .string(id) = record["emoji"], let emoji = emoji[id],
                  let name = ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute(emoji)), textColor: color) else { return span }
            record["emoji"] = .string(name)
            return .record(record)
        })
    }

    private static func patternImage(_ fileId: Int64, model: ChatAccessoryModel, images: ChatLoomBubbleImages, scale: CGFloat) -> String? {
        let context = model.context
        let account = context.account
        let size = CGSize(width: 64, height: 64)
        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
        let name = "chatreplypattern:\(account.peerId):\(fileId):\(scale)"
        let files = context.inlinePacksContext.load(fileId: fileId)
        let signal = files |> mapToSignal { file -> Signal<ImageDataTransformation, NoError> in
            guard let file else { return .complete() }
            let reference = FileMediaReference.standalone(media: file)
            if file.isAnimatedSticker || file.isVideoSticker {
                return chatMessageAnimatedSticker(postbox: account.postbox, file: reference, small: true, scale: scale, size: size, fetched: true, isVideo: file.isVideoSticker)
            }
            return chatMessageSticker(postbox: account.postbox, file: reference, small: true, scale: scale, fetched: true)
        }
        let resource = ChatLoomImageResource(signal: signal, arguments: arguments, cached: .single(nil), cache: { _ in }, fetch: nil)
        return images.request(name: name, resource: resource) ? name : nil
    }

    private static func patternPlacements(_ name: String, width: CGFloat, hasGift: Bool) -> [Value] {
        var positions: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [
            (176, 13, 38), (349, 36, 58), (132, 64, 46), (241, 64, 54),
            (68, 121, 44), (178, 122, 47), (315, 122, 47)
        ]
        if !hasGift { positions.append((51, 45, 58)) }
        return positions.enumerated().map { index, position in
            let size = position.size / 3
            let frame = CGRect(x: width - position.x / 3 - size / 2, y: position.y / 3 - size / 2, width: size, height: size)
            let opacity: CGFloat = 0.3 * (1 - position.x / 400)
            return placement(frame, ["id": .int(index), "name": .string(name), "opacity": .double(Double(opacity))])
        }
    }
}

final class ChatLoomDrawnReplyFlight {
    private static let document = try? LoomScreenSource.bundled(id: "chat.history.drawn.reply-flight", bundle: .module).bundledDocument()

    let view: LoomView
    private let registry: LoomHostText
    private let images: ChatLoomBubbleImages
    private var names: [String] = []
    private var registrations: [ChatLoomTextBubble.Registration] = []
    private var revision = 0

    init?(item: ChatCompactTextItem, bounds: CGRect, theme: LoomTheme) {
        guard let document = Self.document else { return nil }
        let registry = LoomHostText(limit: 8, costLimit: 256 * 1024, keepsTextForRegistration: true)
        let images = ChatLoomBubbleImages(limit: 32)
        var theme = theme
        let fallback = theme.images
        theme.images = { [weak images] name in images?.image(name) ?? fallback?(name) }
        let source = ChatLoomDrawnInlineEmoji().attach(context: item.context, fallback: nil)
        self.registry = registry
        self.images = images
        self.view = LoomView(document: document, theme: theme, frame: bounds, images: source, trust: .app,
                             startsSources: false, rendersInitially: false, hostTextRegistry: registry)
        self.view.backgroundToken = "clear"
        self.view.acceptsFocus = false
        update(item)
    }

    func update(_ item: ChatCompactTextItem) {
        revision += 1
        images.beginScope()
        let presentation = item.compactReply.flatMap { reply -> ChatLoomDrawnReply.Presentation? in
            guard ChatLoomTextBubble.valid(reply.frame) else { return nil }
            return ChatLoomDrawnReply.admit(reply, prefix: "flight-reply-\(revision).", palette: view.theme.identity,
                                           registry: registry, images: images, remainingEntries: 4, remainingCost: 128 * 1024)
        }
        let nextNames = images.endScope()
        view.runtime.set("reply", presentation?.value ?? .null)
        view.updateNow()
        images.release(names)
        registrations.forEach { registry.unregister($0.id) }
        if let presentation {
            names = nextNames
            registrations = presentation.registrations
        } else {
            images.release(nextNames)
            names = []
            registrations = []
        }
    }
}
