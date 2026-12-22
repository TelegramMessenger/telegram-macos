import Foundation
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import InlineStickerLayer
import InputView
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import LoomAppKit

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
        var pictures: [(id: String, image: CGImage)] = []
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
        var icons: [String: Value] = [:]
        for (picture, name) in zip(pictures, names) {
            icons[picture.id] = size(picture.image.backingSize, ["name": .string(name)])
        }
        var thumb: Value = .null
        let thumbnail = textPreview ? nil : (
            (model as? ReplyModel)?.thumbnail(scale: scale) ?? (model as? StoryReplyModel)?.thumbnail(scale: scale)
        )
        if let thumbnail {
            let resource = ChatLoomImageResource(signal: thumbnail.signal, arguments: thumbnail.arguments, cached: thumbnail.cached(scale: scale),
                                                 cache: { thumbnail.cache($0, scale: scale) }, fetch: thumbnail.fetch)
            guard store.request(name: thumbnail.name, resource: resource) else { return nil }
            thumb = size(thumbnail.arguments.boundingSize, ["name": .string(thumbnail.name), "story": .bool(model is StoryReplyModel)])
        }
        var pattern: Value = .null
        if let fileId = model.presentation.pattern {
            guard let name = patternImage(fileId, model: model, images: store, scale: scale) else { return nil }
            pattern = .string(name)
        }
        var info: Value = .null
        var particle: Value = .null
        if model.isSummarize {
            let icon = TelegramThemeHooks.shared.image(.menuCocoon).precomposed(colors.main)
            let star = TelegramThemeHooks.shared.image(.starReactionParticle).precomposed()
            guard let names = store.admit([icon, star]) else { return nil }
            particle = .string(names[1])
            info = .string(names[0])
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
        switch ChatLoomAdmittedTexts.admit(batch, in: registry, remainingEntries: remainingEntries,
                                          remainingCost: remainingCost, requireSpanGenerations: false) {
        case let .success(value): admitted = value
        case .failure where textPreview: admitted = nil
        case .failure: return nil
        }
        let cost = admitted?.cost ?? 0
        let registrations = admitted?.registrations ?? []
        let registeredText = Dictionary(uniqueKeysWithValues: registrations.map { ($0.id, $0.gen) })
        let textValues = text.map { part in
            let string = part.text.layout.label.string
            let host = prefix + part.id
            let spans: Value
            if let generation = registeredText[host], let gen = Int(exactly: generation) {
                spans = LoomHostText.spans(id: host, generation: gen, text: string)
            } else {
                var emoji: [String: TextInputTextCustomEmojiAttribute] = [:]
                let parts = part.spans?.displayRecords(emojis: &emoji) ?? .list([])
                let color = part.spans?.color ?? colors.main
                spans = fallbackSpans(parts, emoji: emoji) {
                    ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute($0)), textColor: color)
                }
            }
            let layout = part.text.layout
            var fields: [String: Value] = ["id": .string(part.id), "spans": spans, "lines": .int(layout.lines.count), "s": .string(string)]
            if textPreview, registeredText[host] == nil {
                fields["fallbackWidth"] = .double(Double(part.text.constrainedWidth))
            }
            return size(layout.size, fields)
        }

        let loading: Value
        if let reference = model as? ChatLoadingReferenceModel {
            loading = .record(["story": .bool(reference.story), "quote": .bool(reference.displaysQuote)])
        } else {
            loading = .null
        }
        let gift = model.presentation.giftEmojiFileId.flatMap {
            ChatLoomDrawnInlineEmoji.register(InlineStickerItem(source: .attribute(.init(fileId: $0, file: nil, emoji: ""))),
                                              textColor: colors.main, policy: .playCount(2))
        }
        let panel = placement(frame, [
            "plate": .string(ChatLoomTextBubble.color(model.presentation.background)),
            "modern": .bool(model.modelType == .modern),
            "side": .bool(model.isSideAccessory),
            "main": .string(main),
            "bar": model.drawLine ? ChatLoomReplyBar(colors: colors).value : .null,
            "thumb": thumb,
            "quote": icons["quote"] ?? .null,
            "poll": icons["poll"] ?? .null,
            "pattern": pattern,
            "pg": .bool(model.presentation.giftEmojiFileId != nil),
            "gift": gift.map(Value.string) ?? .null,
            "info": info,
            "top": .double(Double(model.topOffset)),
            "li": .double(Double(model.leftInset)),
            "mi": .double(Double(model.mediaInset)),
            "metrics": .record(model.plate.values),
            "th": .double(Double(title?.layout.size.height ?? 0)),
            "eh": .double(Double(excerpt?.layout.size.height ?? 0)),
            "scale": .double(Double(scale)),
            "particle": particle,
            "summarize": .bool(model.isSummarize),
            "text": .list(textValues),
            "loading": loading,
        ])
        return Presentation(value: panel, registrations: registrations, cost: cost)
    }

    private static func placement(_ frame: CGRect, _ fields: [String: Value] = [:]) -> Value {
        var record = LoomRecord(fields)
        record["x"] = .double(frame.minX)
        record["y"] = .double(frame.minY)
        record["w"] = .double(frame.width)
        record["h"] = .double(frame.height)
        return .record(record)
    }

    private static func size(_ size: CGSize, _ fields: [String: Value]) -> Value {
        var record = LoomRecord(fields)
        record["w"] = .double(size.width)
        record["h"] = .double(size.height)
        return .record(record)
    }

    private static func fallbackSpans(_ value: Value, emoji: [String: TextInputTextCustomEmojiAttribute],
                                      register: (TextInputTextCustomEmojiAttribute) -> String?) -> Value {
        guard !emoji.isEmpty, case let .list(spans) = value else { return value }
        return .list(spans.map { span in
            guard case var .record(record) = span, case let .string(id) = record["emoji"], let emoji = emoji[id],
                  let name = register(emoji) else { return span }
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
                return chatMessageAnimatedSticker(postbox: account.postbox, file: reference, small: true, scale: scale, size: size, fetched: true, isVideo: file.isVideoSticker)
            }
            return chatMessageSticker(postbox: account.postbox, file: reference, small: true, scale: scale, fetched: true)
        }
        let resource = ChatLoomImageResource(signal: signal, arguments: arguments, cached: .single(nil), cache: { _ in }, fetch: nil)
        return images.request(name: name, resource: resource) ? name : nil
    }
}

public final class ChatLoomReplySurface {
    public let view: LoomView
    private let registry: LoomHostText
    private let images: ChatLoomBubbleImages
    private var names: [String] = []
    private var registrations: [ChatLoomTextBubble.Registration] = []
    private var revision = 0

    public init(context: any AccountContextProtocol, document: Document, bounds: CGRect, theme: LoomTheme) {
        let registry = LoomHostText(limit: 8, costLimit: 256 * 1024, keepsTextForRegistration: true)
        let images = ChatLoomBubbleImages(limit: 32)
        var theme = theme
        let fallback = theme.images
        theme.images = { [weak images] name in images?.image(name) ?? fallback?(name) }
        let source = ChatLoomDrawnInlineEmoji().attach(context: context, fallback: nil)
        self.registry = registry
        self.images = images
        self.view = LoomView(document: document, theme: theme, frame: bounds, images: source, trust: .app,
                             startsSources: false, rendersInitially: false, hostTextRegistry: registry)
        self.view.backgroundToken = "clear"
        self.view.acceptsFocus = false
    }

    @discardableResult
    public func update(model: ChatAccessoryModel?, frame: CGRect) -> Bool {
        update(model: model, frame: frame, textPreview: false)
    }

    @discardableResult
    public func updateTextPreview(model: ReplyModel, frame: CGRect) -> Bool {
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
        return presentation != nil
    }
}
