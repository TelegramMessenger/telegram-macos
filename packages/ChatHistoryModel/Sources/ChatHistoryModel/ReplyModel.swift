import Foundation; import LoomApp
import LocalAnimations
import LoomUI
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaImages
import ChatModeTypes

public struct ChatReplyThumbnail {
    let size: CGSize
    let radius: CGFloat
    let media: EngineRawMedia
    public let dimensions: CGSize
    let round: Bool
    public let signal: Signal<ImageDataTransformation, NoError>
    public let fetch: (() -> Disposable)?
    let source: String

    public var name: String {
        let mediaKey = media.id.map { "\($0.namespace):\($0.id)" } ?? "\(ObjectIdentifier(media))"
        return "chatreplythumbnail:\(source):\(mediaKey):\(size.width):\(radius)"
    }

    public var arguments: TransformImageArguments {
        TransformImageArguments(corners: LoomImageOptions(radius: round ? size.width / 2 : radius),
                                imageSize: dimensions.aspectFilled(size), boundingSize: size)
    }

    public func cached(scale: CGFloat) -> Signal<TransformImageResult?, NoError> {
        cachedMedia(media: media, arguments: arguments, scale: scale)
    }

    public func cache(_ result: TransformImageResult, scale: CGFloat) {
        cacheMedia(result, media: media, arguments: arguments, scale: scale)
    }

    static func make(
        media: EngineRawMedia,
        account: Account,
        plate: ChatAccessoryPlate,
        scale: CGFloat,
        source: String,
        isSpoilered: Bool,
        round: Bool,
        supportsStickers: Bool,
        imageRef: (TelegramMediaImage) -> ImageMediaReference,
        fileRef: (TelegramMediaFile) -> FileMediaReference
    ) -> ChatReplyThumbnail? {
        let size = plate.thumbnail
        let dimensions: CGSize
        let signal: Signal<ImageDataTransformation, NoError>
        var fetch: (() -> Disposable)?
        if let image = media as? TelegramMediaImage {
            guard let imageSize = largestRepresentationForPhoto(image)?.dimensions.size else { return nil }
            dimensions = imageSize
            let ref = imageRef(image)
            signal = isSpoilered
                ? chatSecretPhoto(account: account, imageReference: ref, scale: scale)
                : chatMessagePhotoThumbnail(account: account, imageReference: ref, scale: scale)
            fetch = { chatMessagePhotoInteractiveFetched(account: account, imageReference: ref).start() }
        } else if let file = media as? TelegramMediaFile {
            guard let fileSize = file.dimensions?.size ?? largestImageRepresentation(file.previewRepresentations)?.dimensions.size ?? (file.isAnimatedSticker ? size : nil) else { return nil }
            dimensions = fileSize
            let ref = fileRef(file)
            if file.isVideo {
                signal = isSpoilered
                    ? chatSecretMessageVideo(account: account, fileReference: ref, scale: scale)
                    : chatMessageVideoThumbnail(account: account, fileReference: ref, scale: scale, synchronousLoad: false)
            } else if supportsStickers && file.isAnimatedSticker {
                signal = chatMessageAnimatedSticker(engine: TelegramEngine(account: account), file: ref, small: true, scale: scale, size: dimensions.aspectFitted(size), fetched: true, isVideo: file.isVideoSticker)
            } else if supportsStickers && file.isSticker {
                signal = chatMessageSticker(engine: TelegramEngine(account: account), file: ref, small: true, scale: scale, fetched: true)
            } else if let representation = firstImageRepresentation(file.previewRepresentations) {
                let ref = imageRef(TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 0), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))
                signal = isSpoilered
                    ? chatSecretPhoto(account: account, imageReference: ref, scale: scale)
                    : chatWebpageSnippetPhoto(account: account, imageReference: ref, scale: scale, small: true, synchronousLoad: true)
            } else {
                return nil
            }
        } else {
            return nil
        }
        return ChatReplyThumbnail(size: size, radius: plate.radius, media: media, dimensions: dimensions, round: round, signal: signal, fetch: fetch, source: source)
    }
}

private func supportedReplyThumbnailMedia(_ media: EngineRawMedia?) -> EngineRawMedia? {
    if let image = media as? TelegramMediaImage { return image }
    if let file = media as? TelegramMediaFile, (file.isVideo || file.isSticker || file.isGraphicFile), !file.isVideoSticker { return file }
    return nil
}

extension ChatAccessoryModel {
    func replyQuote(_ quote: (text: String, entities: [MessageTextEntity])) -> ChatTextSpans {
        let spoilers = quote.entities.filter { $0.type == .Spoiler }.map(\.range)
        let entities = quote.entities.filter { entity in
            switch entity.type {
            case .CustomEmoji: return !spoilers.contains { $0.overlaps(entity.range) }
            case .BlockQuote, .Pre, .FormattedDate: return false
            default: return true
            }
        }
        let color = presentation.enabledText
        return ChatTextSpans(message: quote.text, entities: entities, fontSize: 13, color: color, linkColor: color, codeColor: color,
                             spoilers: true, emoji: .embedded([:])) { _, text in text }
            ?? ChatTextSpans(quote.text, color: color, font: .normal(13))
    }

    public func thumbnail(of message: EngineRawMessage, round: Bool = false, scale: CGFloat) -> ChatReplyThumbnail? {
        guard let media = updatedMedia else { return nil }
        let reference = MessageReference(message)
        let isCovered = context.coversMedia(of: message)
        return ChatReplyThumbnail.make(
            media: media, account: context.account, plate: plate, scale: scale,
            source: "message:\(message.id):\(isCovered)", isSpoilered: isCovered, round: round, supportsStickers: true,
            imageRef: { .message(message: reference, media: $0) },
            fileRef: { .message(message: reference, media: $0) }
        )
    }

    fileprivate func measureReply() {
        if width > 0 {
            measureSize(width, sizeToFit: sizeToFit)
        } else {
            size = NSMakeSize(width, plate.minimumHeight + topOffset)
        }
    }
}

public class ReplyModel: ChatAccessoryModel {
    private let parent: EngineRawMessage?
    private let replyMessageId: EngineMessage.Id
    public private(set) var replyMessage: EngineRawMessage?
    public func replyIsCopyProtected(cachedData: EngineCachedPeerData?) -> Bool {
        replyMessage.map { $0.isCopyProtected(cachedData: $0.id.peerId == parent?.id.peerId ? cachedData : nil) } == true
    }
    private let isPinned: Bool
    private let customHeader: String?
    private let translate: ChatLiveTranslateContext.State.Result?
    private let forceClassic: Bool
    private let plainHeader: Bool
    public private(set) var pollIcon: LoomPixelImage?
    private let quote: EngineMessageReplyQuote?
    private let innerSubject: EngineMessageReplyInnerSubject?

    public init(message: EngineRawMessage?, replyMessageId: EngineMessage.Id, context: any AccountContextProtocol, replyMessage: EngineRawMessage? = nil, quote: EngineMessageReplyQuote? = nil, innerSubject: EngineMessageReplyInnerSubject? = nil, isPinned: Bool = false, presentation: ChatAccessoryPresentation? = nil, customHeader: String? = nil, drawLine: Bool = true, dismissReply: (() -> Void)? = nil, translate: ChatLiveTranslateContext.State.Result? = nil, forceClassic: Bool = false, plainHeader: Bool = false) {
        self.parent = message
        self.replyMessageId = replyMessageId
        self.isPinned = isPinned
        self.customHeader = customHeader
        self.translate = translate
        self.forceClassic = forceClassic
        self.plainHeader = plainHeader
        self.quote = quote
        self.innerSubject = innerSubject
        super.init(context: context, presentation: presentation, drawLine: drawLine)

        if let replyMessage {
            make(with: replyMessage)
            nodeReady.set(.single(true))
        } else {
            make(with: nil)
            let signal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: replyMessageId)) |> deliverOnMainQueue
            nodeReady.set(signal |> map { [weak self] message -> Bool in
                self?.make(with: message?._asMessage(), isLoading: message == nil && forceClassic)
                if message == nil { dismissReply?() }
                return message != nil
            })
        }
    }

    public override var quoteIcon: LoomPixelImage? { quote != nil && parent?.replyAttribute?.isQuote != false ? presentation.quoteIcon : super.quoteIcon }
    public override var modelType: ChatAccessoryModel.ModelType { (isPinned || forceClassic) ? .classic : super.modelType }
    public override var mediaInset: CGFloat { updatedMedia != nil ? plate.mediaInset : 0 }
    public override var updatedMedia: EngineRawMedia? {
        guard let replyMessage, replyMessage.restrictedText(context.contentSettings) == nil else { return supportedReplyThumbnailMedia(quote?.media) }
        return supportedReplyThumbnailMedia(quote?.media ?? (replyMessage.containsSecretMedia ? nil : replyMessage.anyMedia))
    }

    public func thumbnail(scale: CGFloat) -> ChatReplyThumbnail? {
        replyMessage.flatMap { thumbnail(of: $0, round: (updatedMedia as? TelegramMediaFile)?.isInstantVideo == true, scale: scale) }
    }

    private func make(with message: EngineRawMessage?, isLoading: Bool = true) {
        self.replyMessage = message

        if let message {
            let enabled = presentation.enabledText
            let text: ChatTextSpans
            let isRestricted = message.restrictedText(context.contentSettings) != nil
            if let translate, !isRestricted, let translation = message.attributes.translatedText(toLang: translate.toLang) {
                text = ChatTextSpans(translation.entities.reduce(translation.text) { $1.type == .Spoiler ? $0.spoiler(NSRange($1.range)) : $0 }, color: enabled, font: .normal(.text))
            } else if let quote {
                let quoteText = messageReplyQuoteText(quote)
                if quoteText.text.isEmpty, let media = quote.media {
                    let preview = chatListPreviewText(context: context, for: EngineRawMessage(media, stableId: 0, messageId: replyMessageId), isReplied: true)
                    text = ChatTextSpans(preview: preview, color: enabled, keepsFaces: false)
                } else {
                    text = replyQuote(quoteText)
                }
            } else {
                let subject = innerSubject ?? parent?.replyAttribute?.innerSubject
                var preview = chatListPreviewText(context: context, for: message, isReplied: true, innerSubject: subject)
                if !isRestricted, let poll = message.media.first as? TelegramMediaPoll {
                    let isIncoming = parent?.isIncoming(context.account, presentation.app.bubbled) ?? true
                    if case .pollOption = subject {
                        let isMultiple = switch poll.kind { case let .poll(multiple), let .quiz(multiple): multiple }
                        pollIcon = presentation.app.chat.pollReplyOptionIcon(isIncoming, presentation.app.bubbled, isMultiple: isMultiple)
                    } else {
                        pollIcon = presentation.app.chat.pollReplyIcon(isIncoming, presentation.app.bubbled)
                    }
                    let range = preview.text.nsstring.range(of: "📊 ")
                    if range.location != NSNotFound { preview.replace(range, with: "") }
                } else {
                    pollIcon = nil
                }
                text = ChatTextSpans(preview: preview, color: enabled, keepsFaces: false)
            }

            let main = presentation.colors.main
            var header: ChatTextSpans
            if let customHeader {
                header = ChatTextSpans(customHeader, color: main, font: .medium(.text))
            } else {
                var title: String?
                if isPinned {
                    title = L.chat.headerPinnedMessage
                } else {
                    title = message.effectiveAuthor?.displayTitle
                    if let info = message.forwardInfo, quote == nil || message.isImported || message.attributes.contains(where: { $0 is SourceReferenceMessageAttribute }) {
                        title = info.authorTitle
                    }
                    if parent?.id == message.id {
                        for case let attr as QuotedReplyMessageAttribute in message.attributes {
                            title = attr.authorName ?? attr.peerId.flatMap { message.peers[$0]?.displayTitle } ?? ""
                        }
                    }
                    if modelType == .classic {
                        title = quote != nil ? L.chat.replyQuotePanelTitle(title ?? "") : L.chat.replyMessagePanelTitle(title ?? "")
                    }
                }
                header = ChatTextSpans(title ?? "", color: presentation.colors.secondary ?? main, font: .medium(.text))
                if !plainHeader, let parent, parent.id.peerId != replyMessageId.peerId, let peer = message.peers[message.id.peerId] {
                    if peer.isChannel {
                        header = ChatTextSpans.icon("Icon_Reply_Channel", color: main, font: .normal(.text)).appending(header)
                    } else if peer.isGroup || peer.isSupergroup {
                        header = header.appending(ChatTextSpans.icon("Icon_Reply_Group", color: main, font: .normal(.text)))
                            .appending(ChatTextSpans(peer.compactDisplayTitle, color: main, font: .medium(.text)))
                    } else if peer.isUser {
                        header = ChatTextSpans.icon("Icon_Reply_User", color: main, font: .normal(.text)).appending(header)
                    }
                }
            }

            let maxLines: Int32 = quote != nil && message.replyAttribute == nil && modelType == .modern ? 8 : 1
            setReplyText(header: header, message: text.previewPrefix(lines: Int(maxLines)), messageLineLimit: maxLines, messageCutout: cutout)
        } else {
            setReplyText(header: nil, message: ChatTextSpans(isLoading ? L.messages.replyLoadingLoading : L.messages.deletedMessage, color: presentation.enabledText, font: .normal(.text)), messageCutout: cutout)
        }

        if !isLoading { measureReply() }
    }
}

public class StoryReplyModel: ChatAccessoryModel {
    private let msg: EngineRawMessage
    private let story: Stories.StoredItem
    private let storyId: EngineStoryId

    public init(message: EngineRawMessage, storyId: EngineStoryId, story: Stories.StoredItem, context: any AccountContextProtocol, presentation: ChatAccessoryPresentation? = nil) {
        self.msg = message
        self.storyId = storyId
        self.story = story
        super.init(context: context, presentation: presentation, drawLine: true)
        if let peer = message.peers[storyId.peerId] {
            setReplyText(header: ChatTextSpans(peer.displayTitle, color: self.presentation.colors.main, font: .medium(.text)),
                         message: ChatTextSpans(isUnsupported ? L.chatList.storyUnsupported : L.chatList.story, color: self.presentation.disabledText, font: .normal(.text)),
                         messageCutout: cutout)
            measureReply()
        }
    }

    public var isUnsupported: Bool {
        if case let .item(item) = story { return item.media is TelegramMediaUnsupported }
        return false
    }

    public override var mediaInset: CGFloat { plate.mediaInset }
    public override var cutout: TextSystem.AttributedParagraphOptions.Cutouts? { plate.cutout }
    public override var updatedMedia: EngineRawMedia? {
        guard case let .item(item) = story else { return nil }
        return supportedReplyThumbnailMedia(item.media)
    }

    public func thumbnail(scale: CGFloat) -> ChatReplyThumbnail? {
        guard let peer = msg.peers[storyId.peerId], let peerReference = PeerReference(peer),
              let media = updatedMedia, case let .item(item) = story else { return nil }
        return ChatReplyThumbnail.make(
            media: media, account: context.account, plate: plate, scale: scale,
            source: "story:\(storyId.peerId):\(item.id)", isSpoilered: false, round: false, supportsStickers: false,
            imageRef: { .story(peer: peerReference, id: item.id, media: $0) },
            fileRef: { .story(peer: peerReference, id: item.id, media: $0) }
        )
    }
}

public class SummarizeReplyModel: ChatAccessoryModel {
    public let dismiss: () -> Void

    public init(context: any AccountContextProtocol, presentation: ChatAccessoryPresentation? = nil, dismiss: @escaping () -> Void) {
        self.dismiss = dismiss
        super.init(context: context, presentation: presentation, drawLine: true)
        isSummarize = true
        setReplyText(header: ChatTextSpans(L.aiSummary.title, color: self.presentation.colors.main, font: .medium(.text)),
                     message: ChatTextSpans(L.aiSummary.clickToSeeOriginal, color: self.presentation.colors.main.withAlphaComponent(0.8), font: .normal(.text)))
        measureReply()
    }
}

public class ExpiredStoryReplyModel: ChatAccessoryModel {
    public init(message: EngineRawMessage, storyId: EngineStoryId, context: any AccountContextProtocol, presentation: ChatAccessoryPresentation? = nil) {
        super.init(context: context, presentation: presentation, drawLine: true)
        guard let peer = message.peers[storyId.peerId] else { return }
        let disabled = self.presentation.disabledText
        let label = ChatTextSpans(TINY_SPACE + L.chat.replyExpiredStory, color: disabled, font: .normal(.text))
        let icon = ChatTextSpans.embedded(LocalAnimatedSticker.expired_story.monochromeFile, color: disabled, font: .normal(.text))
        setReplyText(header: ChatTextSpans(peer.displayTitle, color: self.presentation.colors.main, font: .medium(.text)), message: icon.appending(label))
        measureReply()
    }
}
