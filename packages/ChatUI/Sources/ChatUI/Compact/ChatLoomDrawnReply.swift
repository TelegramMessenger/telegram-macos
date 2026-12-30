import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InlineText; import InlineStickers
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import PlatformServices

enum ChatLoomDrawnReply {
    struct Presentation {
        let value: Value
        let registrations: [ChatLoomTextBubble.Registration]
        let cost: Int
    }

    static func admit(_ reply: ChatCompactReply, prefix: String, palette: Int, registry: LoomHostText, images store: ChatLoomBubbleImages,
                      remainingEntries: Int, remainingCost: Int) -> Presentation? {
        admit(reply.model, frame: reply.frame, prefix: prefix, palette: palette, registry: registry, images: store,
              remainingEntries: remainingEntries, remainingCost: remainingCost)
    }

    static func admit(_ model: ChatAccessoryModel, frame: CGRect, prefix: String, palette: Int, registry: LoomHostText,
                      images store: ChatLoomBubbleImages, remainingEntries: Int, remainingCost: Int, textPreview: Bool = false) -> Presentation? {
        let colors = model.presentation.colors
        let main = ChatLoomTextBubble.color(colors.main)
        let scale = System.backingScale
        var pictures: [(id: String, image: LoomPixelImage)] = []
        if let icon = model.quoteIcon {
            pictures.append(("quote", icon))
        }
        let title = model.measuredHistoryHeader
        let excerpt = model.measuredHistoryMessage
        let pollIcon = (model as? ReplyModel)?.pollIcon
        if let pollIcon {
            pictures.append(("poll", pollIcon))
        }
        guard let names = store.admit(pictures.map(\.image)) else { return nil }
        var icons: [String: Artwork] = [:]
        for (picture, name) in zip(pictures, names) {
            icons[picture.id] = Artwork(name: name, size: picture.image.backingSize)
        }
        var thumb: Artwork?
        let thumbnail = textPreview ? nil : (
            (model as? ReplyModel)?.thumbnail(scale: scale) ?? (model as? StoryReplyModel)?.thumbnail(scale: scale)
        )
        if let thumbnail {
            let resource = ChatLoomImageResource(signal: thumbnail.signal, arguments: thumbnail.arguments, cached: thumbnail.cached(scale: scale),
                                                 cache: { thumbnail.cache($0, scale: scale) }, fetch: thumbnail.fetch)
            guard store.request(name: thumbnail.name, resource: resource) else { return nil }
            thumb = Artwork(name: thumbnail.name, size: thumbnail.arguments.boundingSize, story: model is StoryReplyModel)
        }
        var pattern: String?
        if let fileId = model.presentation.pattern {
            guard let name = patternImage(fileId, model: model, images: store, scale: scale) else { return nil }
            pattern = name
        }
        var info: String?, particle: String?
        if model.isSummarize {
            let icon = themeImage(.menuCocoon).precomposed(colors.main)
            let star = themeImage(.starReactionParticle).precomposed()
            guard let names = store.admit([icon, star]) else { return nil }
            particle = names[1]
            info = names[0]
        }
        let layouts: [(id: String, text: ChatAccessoryHistoryText?, spans: ChatTextSpans?)] = [("title", title, model.headerSpans), ("excerpt", excerpt, model.messageSpans)]
        let text = layouts.compactMap { part -> (id: String, text: ChatAccessoryHistoryText, spans: ChatTextSpans?)? in
            guard let text = part.text, !text.layout.label.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return (part.id, text, part.spans)
        }
        let batch = text.compactMap { part -> (id: String, layout: LoomHostTextLayout)? in
            let prepared = ChatLoomPreparedText(part.text.layout, interactions: TextViewInteractions(),
                                                spoilerColor: model.presentation.app.colors.text, emojiMinWidth: 0)
            guard let layout = prepared.hostLayout() else { return nil }
            return (prefix + part.id, layout.withPaletteIdentity(palette))
        }
        let admitted: ChatLoomAdmittedTexts?
        switch ChatLoomAdmittedTexts.admit(batch, in: registry, images: store, remainingEntries: remainingEntries,
                                          remainingCost: remainingCost, requireSpanGenerations: false) {
        case let .success(value): admitted = value
        case .failure where textPreview: admitted = nil
        case .failure: return nil
        }
        let cost = admitted?.cost ?? 0
        let registrations = admitted?.registrations ?? []
        let registeredText = Dictionary(uniqueKeysWithValues: registrations.map { ($0.id, $0.gen) })
        let textValues = text.map { part -> Line in
            let string = part.text.layout.label.string
            let host = prefix + part.id
            let spans: Value
            if let admitted, let generation = registeredText[host], let gen = Int(exactly: generation) {
                spans = admitted.spans(id: host, generation: gen, text: string)
            } else {
                var emoji: [String: TextInputTextCustomEmojiAttribute] = [:]
                let parts = part.spans?.displayRecords(emojis: &emoji) ?? .list([])
                spans = fallbackSpans(parts, emoji: emoji, color: part.spans?.color ?? colors.main)
            }
            let layout = part.text.layout
            return Line(id: part.id, s: string, spans: spans, lines: layout.lines.count, w: layout.size.width, h: layout.size.height,
                        fallbackWidth: textPreview && registeredText[host] == nil ? part.text.constrainedWidth : nil)
        }

        let loading = (model as? ChatLoadingReferenceModel).map { Loading(story: $0.story, quote: $0.displaysQuote) }
        let gift = model.presentation.giftEmojiFileId.flatMap {
            emoji($0, color: colors.main, policy: .playCount(2))
        }
        let panel = ChatLoomDrawnRecord.placed(frame, Panel(
            plate: ChatLoomTextBubble.color(model.presentation.background), main: main,
            modern: model.modelType == .modern, side: model.isSideAccessory, pg: model.presentation.giftEmojiFileId != nil, summarize: model.isSummarize,
            bar: model.drawLine ? ChatLoomReplyBar(colors: colors).value : nil, metrics: .record(model.plate.values),
            thumb: thumb, quote: icons["quote"], poll: icons["poll"], pattern: pattern, gift: gift, info: info, particle: particle,
            top: model.topOffset, li: model.leftInset, mi: model.mediaInset,
            th: Double(title?.layout.size.height ?? 0), eh: Double(excerpt?.layout.size.height ?? 0), scale: scale, text: textValues, loading: loading
        ))
        return Presentation(value: panel, registrations: registrations, cost: cost)
    }

    private struct Artwork: Encodable {
        let name: String
        let w, h: Double
        let story: Bool?

        init(name: String, size: CGSize, story: Bool? = nil) {
            (self.name, w, h, self.story) = (name, size.width, size.height, story)
        }
    }

    private struct Line: Encodable {
        let id, s: String
        let spans: Value
        let lines: Int
        let w, h: Double
        let fallbackWidth: Double?
    }

    private struct Loading: Encodable { let story, quote: Bool }

    private struct Panel: Encodable {
        let plate, main: String
        let modern, side, pg, summarize: Bool
        let bar: Value?
        let metrics: Value
        let thumb, quote, poll: Artwork?
        let pattern, gift, info, particle: String?
        let top, li, mi, th, eh, scale: Double
        let text: [Line]
        let loading: Loading?
    }

    private static func emoji(_ fileId: Int64, color: PlatformColor, policy: LottiePlayPolicy) -> String? {
        ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute(.init(fileId: fileId, file: nil, emoji: ""))),
                                         textColor: color, policy: policy)
    }

    private static func fallbackSpans(_ value: Value, emoji: [String: TextInputTextCustomEmojiAttribute], color: PlatformColor) -> Value {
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
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
        let name = "chatreplypattern:\(account.peerId):\(fileId):\(scale)"
        let files = context.inlinePacksContext.load(fileId: fileId)
        let signal = files |> mapToSignal { file -> Signal<ImageDataTransformation, NoError> in
            guard let file else { return .complete() }
            let reference = FileMediaReference.standalone(media: file)
            if file.isAnimatedSticker || file.isVideoSticker {
                return chatMessageAnimatedSticker(engine: context.engine, file: reference, small: true, scale: scale, size: size, fetched: true, isVideo: file.isVideoSticker)
            }
            return chatMessageSticker(engine: context.engine, file: reference, small: true, scale: scale, fetched: true)
        }
        let resource = ChatLoomImageResource(signal: signal, arguments: arguments, cached: .single(nil), cache: { _ in }, fetch: nil)
        return images.request(name: name, resource: resource) ? name : nil
    }
}

final class ChatLoomReplySurface {
    let view: LoomView
    private let registry: LoomHostText
    private let images: ChatLoomBubbleImages
    private var names: [String] = []
    private var frames: [FrameSourceRegistration] = []
    private var registrations: [ChatLoomTextBubble.Registration] = []
    private var revision = 0

    init(context: any AccountContextProtocol, document: Document, bounds: CGRect, theme: LoomTheme) {
        let registry = LoomHostText(limit: 8, costLimit: 256 * 1024, keepsTextForRegistration: true)
        let images = ChatLoomBubbleImages(limit: 32)
        var theme = theme
        let fallback = theme.images
        theme.images = { [weak images] name in images?.image(name) ?? fallback?(name) }
        let source = images.inlineEmoji.attach(context: context, fallback: nil)
        self.registry = registry
        self.images = images
        self.view = LoomView(document: document, theme: theme, frame: bounds, images: source, trust: .app,
                             startsSources: false, rendersInitially: false, hostTextRegistry: registry)
        self.view.backgroundToken = "clear"
        self.view.acceptsFocus = false
    }

    @discardableResult
    func update(model: ChatAccessoryModel?, frame: CGRect) -> Bool {
        update(model: model, frame: frame, textPreview: false)
    }

    @discardableResult
    func updateTextPreview(model: ReplyModel, frame: CGRect) -> Bool {
        update(model: model, frame: frame, textPreview: true)
    }

    private func update(model: ChatAccessoryModel?, frame: CGRect, textPreview: Bool) -> Bool {
        revision += 1
        images.beginScope()
        let presentation = model.flatMap { model -> ChatLoomDrawnReply.Presentation? in
            guard ChatLoomTextBubble.valid(frame) else { return nil }
            return ChatLoomDrawnReply.admit(model, frame: frame, prefix: "reply-surface-\(revision).", palette: view.theme.identity,
                                           registry: registry, images: images, remainingEntries: 4, remainingCost: 128 * 1024, textPreview: textPreview)
        }
        frames = presentation == nil ? [] : images.frameRegistrations
        let nextNames = images.endScope()
        view.set("reply", presentation?.value ?? .null)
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
        return presentation != nil
    }
}
