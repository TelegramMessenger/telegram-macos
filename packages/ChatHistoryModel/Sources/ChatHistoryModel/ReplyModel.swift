import Foundation; import LoomCore
import FoundationUtils
import LocalAnimations
import LoomUI
import TelegramCore
import SwiftSignalKit
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMediaImages
import ChatModeTypes

public struct ChatReplyThumbnail {
    let size: CGSize
    let radius: CGFloat
    let media: Media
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

    static func dimensions(_ media: Media, size: CGSize) -> CGSize? {
        if let image = media as? TelegramMediaImage {
            return largestRepresentationForPhoto(image)?.dimensions.size
        }
        guard let file = media as? TelegramMediaFile else { return nil }
        return file.dimensions?.size ?? largestImageRepresentation(file.previewRepresentations)?.dimensions.size ?? (file.isAnimatedSticker ? size : nil)
    }

    static func preview(_ file: TelegramMediaFile) -> TelegramMediaImage? {
        guard let representation = firstImageRepresentation(file.previewRepresentations) else { return nil }
        return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [representation], immediateThumbnailData: nil,
                                  reference: nil, partialReference: nil, flags: [])
    }

    static func make(
        media: Media,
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
        guard let dimensions = dimensions(media, size: size) else { return nil }
        let signal: Signal<ImageDataTransformation, NoError>
        var fetch: (() -> Disposable)?
        if let image = media as? TelegramMediaImage {
            let ref = imageRef(image)
            signal = isSpoilered
                ? chatSecretPhoto(account: account, imageReference: ref, scale: scale)
                : chatMessagePhotoThumbnail(account: account, imageReference: ref, scale: scale)
            fetch = { chatMessagePhotoInteractiveFetched(account: account, imageReference: ref).start() }
        } else if let file = media as? TelegramMediaFile {
            let ref = fileRef(file)
            if file.isVideo {
                signal = isSpoilered
                    ? chatSecretMessageVideo(account: account, fileReference: ref, scale: scale)
                    : chatMessageVideoThumbnail(account: account, fileReference: ref, scale: scale, synchronousLoad: false)
            } else if supportsStickers && file.isAnimatedSticker {
                signal = chatMessageAnimatedSticker(postbox: account.postbox, file: ref, small: true, scale: scale, size: dimensions.aspectFitted(size), fetched: true, isVideo: file.isVideoSticker)
            } else if supportsStickers && file.isSticker {
                signal = chatMessageSticker(postbox: account.postbox, file: ref, small: true, scale: scale, fetched: true)
            } else if let preview = preview(file) {
                let ref = imageRef(preview)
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

private func supportedReplyThumbnailMedia(_ media: Media?) -> Media? {
    if let image = media as? TelegramMediaImage { return image }
    if let file = media as? TelegramMediaFile, (file.isVideo || file.isSticker || file.isGraphicFile), !file.isVideoSticker { return file }
    return nil
}

extension ChatAccessoryModel {
    func replyQuote(_ quote: (text: String, entities: [MessageTextEntity])) -> ChatTextSpans {
        let spoilers = quote.entities.compactMap { entity -> Range<Int>? in
            if case .Spoiler = entity.type { return entity.range } else { return nil }
        }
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

    fileprivate func measureReply() {
        if width > 0 {
            measureSize(width, sizeToFit: sizeToFit)
        } else {
            size = NSMakeSize(width, plate.minimumHeight + topOffset)
        }
    }
}

public class ReplyModel: ChatAccessoryModel {
    private let parent: Message?
    private let replyMessageId: MessageId
    public private(set) var replyMessage: Message?
    public func replyIsCopyProtected(cachedData: CachedPeerData?) -> Bool {
        replyMessage.map { $0.isCopyProtected(cachedData: $0.id.peerId == parent?.id.peerId ? cachedData : nil) } == true
    }
    private let isPinned: Bool
    private let headerAsName: Bool
    private let customHeader: String?
    private let translate: ChatLiveTranslateContext.State.Result?
    private let forceClassic: Bool
    private let plainHeader: Bool
    public private(set) var pollIcon: LoomPixelImage?
    private let quote: EngineMessageReplyQuote?
    private let innerSubject: EngineMessageReplyInnerSubject?

    public init(message: Message?, replyMessageId: MessageId, context: any AccountContextProtocol, replyMessage: Message? = nil, quote: EngineMessageReplyQuote? = nil, innerSubject: EngineMessageReplyInnerSubject? = nil, isPinned: Bool = false, presentation: ChatAccessoryPresentation? = nil, headerAsName: Bool = false, customHeader: String? = nil, drawLine: Bool = true, dismissReply: (() -> Void)? = nil, translate: ChatLiveTranslateContext.State.Result? = nil, forceClassic: Bool = false, plainHeader: Bool = false, usesHistoryText: Bool = false) {
        self.parent = message
        self.replyMessageId = replyMessageId
        self.isPinned = isPinned
        self.replyMessage = replyMessage
        self.headerAsName = headerAsName
        self.customHeader = customHeader
        self.translate = translate
        self.forceClassic = forceClassic
        self.plainHeader = plainHeader
        self.quote = quote
        self.innerSubject = innerSubject
        super.init(context: context, presentation: presentation, drawLine: drawLine, usesHistoryText: usesHistoryText)

        if let replyMessage {
            make(with: replyMessage)
            nodeReady.set(.single(true))
        } else {
            make(with: nil)
            let signal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: replyMessageId)) |> deliverOnMainQueue
            nodeReady.set(signal |> map { [weak self] message -> Bool in
                self?.make(with: message?._asMessage(), isLoading: false)
                if message == nil { dismissReply?() }
                return message != nil
            })
        }
    }

    public override var quoteIcon: LoomPixelImage? { quote != nil && parent?.replyAttribute?.isQuote != false ? presentation.quoteIcon : super.quoteIcon }
    public override var modelType: ChatAccessoryModel.ModelType { (isPinned || forceClassic) ? .classic : super.modelType }
    public override var mediaInset: CGFloat { updatedMedia != nil ? plate.mediaInset : 0 }
    public override var updatedMedia: Media? {
        guard let replyMessage, replyMessage.restrictedText(context.contentSettings) == nil else { return supportedReplyThumbnailMedia(quote?.media) }
        return supportedReplyThumbnailMedia(quote?.media ?? (replyMessage.containsSecretMedia ? nil : replyMessage.anyMedia))
    }

    public func thumbnail(scale: CGFloat) -> ChatReplyThumbnail? {
        guard let message = replyMessage, let media = updatedMedia else { return nil }
        let reference = MessageReference(message)
        let isCovered = context.coversMedia(of: message)
        return ChatReplyThumbnail.make(
            media: media, account: context.account, plate: plate, scale: scale,
            source: "message:\(message.id):\(isCovered)", isSpoilered: isCovered,
            round: (media as? TelegramMediaFile)?.isInstantVideo == true, supportsStickers: true,
            imageRef: { .message(message: reference, media: $0) },
            fileRef: { .message(message: reference, media: $0) }
        )
    }

    private func make(with message: Message?, isLoading: Bool = true) {
        self.replyMessage = message

        if let message {
            var title = message.effectiveAuthor?.displayTitle
            if let info = message.forwardInfo, quote == nil || message.attributes.contains(where: { $0 is SourceReferenceMessageAttribute }) {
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
            if isPinned { title = L.chat.headerPinnedMessage }

            let enabled = presentation.enabledText
            var text: ChatTextSpans?
            let isRestricted = message.restrictedText(context.contentSettings) != nil
            if let translate, !isRestricted, let translateText = message.translationAttribute(toLang: translate.toLang)?.text {
                text = ChatTextSpans(translateText, color: enabled, font: .normal(.text))
            } else if let quote {
                let quoteText = messageReplyQuoteText(quote)
                if quoteText.text.isEmpty, let media = quote.media {
                    let preview = chatListPreviewText(context: context, for: Message(media, stableId: 0, messageId: replyMessageId), isPremium: context.isPremium, isReplied: true)
                    text = ChatTextSpans(preview: preview, color: enabled, keepsFaces: false)
                } else {
                    text = replyQuote(quoteText)
                }
            } else {
                let subject = innerSubject ?? parent?.replyAttribute?.innerSubject
                var preview = chatListPreviewText(context: context, for: message, isPremium: context.isPremium, isReplied: true, innerSubject: subject)
                if !isRestricted, let poll = message.media.first as? TelegramMediaPoll {
                    let isIncoming = parent?.isIncoming(context.account, presentation.app.bubbled) ?? true
                    if case .pollOption = subject {
                        let isMultiple: Bool
                        switch poll.kind {
                        case let .poll(multiple), let .quiz(multiple): isMultiple = multiple
                        }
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
                header = ChatTextSpans(!isPinned || headerAsName ? title ?? "" : L.chat.headerPinnedMessage, color: presentation.colors.secondary ?? main, font: .medium(.text))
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
            if let text {
                setReplyText(header: header, message: text.previewPrefix(lines: Int(maxLines)), messageLineLimit: maxLines, messageCutout: cutout)
            }
        } else {
            setReplyText(header: nil, message: ChatTextSpans(isLoading ? L.messages.replyLoadingLoading : L.messages.deletedMessage, color: presentation.enabledText, font: .normal(.text)), messageCutout: cutout)
        }

        if !isLoading { measureReply() }
    }
}

public class StoryReplyModel: ChatAccessoryModel {
    private let msg: Message
    private let story: Stories.StoredItem
    private let storyId: StoryId

    public init(message: Message, storyId: StoryId, story: Stories.StoredItem, context: any AccountContextProtocol, presentation: ChatAccessoryPresentation? = nil, usesHistoryText: Bool = false) {
        self.msg = message
        self.storyId = storyId
        self.story = story
        super.init(context: context, presentation: presentation, drawLine: true, usesHistoryText: usesHistoryText)
        make(message: message)
    }

    public var isUnsupported: Bool {
        if case let .item(item) = story { return item.media is TelegramMediaUnsupported }
        return false
    }

    public override var mediaInset: CGFloat { plate.mediaInset }
    public override var cutout: TextSystem.AttributedParagraphOptions.Cutouts? { plate.cutout }
    public override var updatedMedia: Media? {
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

    private func make(message: Message) {
        guard let peer = message.peers[storyId.peerId] else { return }
        setReplyText(header: ChatTextSpans(peer.displayTitle, color: presentation.colors.main, font: .medium(.text)),
                     message: ChatTextSpans(isUnsupported ? L.chatList.storyUnsupported : L.chatList.story, color: presentation.disabledText, font: .normal(.text)),
                     messageCutout: cutout)
        measureReply()
    }
}

public class SummarizeReplyModel: ChatAccessoryModel {
    public let dismiss: () -> Void

    public init(messageId _: MessageId, context: any AccountContextProtocol, presentation: ChatAccessoryPresentation? = nil, usesHistoryText: Bool = false, dismiss: @escaping () -> Void) {
        self.dismiss = dismiss
        super.init(context: context, presentation: presentation, drawLine: true, usesHistoryText: usesHistoryText)
        isSummarize = true
        setReplyText(header: ChatTextSpans(L.aiSummary.title, color: self.presentation.colors.main, font: .medium(.text)),
                     message: ChatTextSpans(L.aiSummary.clickToSeeOriginal, color: self.presentation.colors.main.withAlphaComponent(0.8), font: .normal(.text)))
        measureReply()
    }
}

public class ExpiredStoryReplyModel: ChatAccessoryModel {
    private let storyId: StoryId

    public init(message: Message, storyId: StoryId, bubbled _: Bool, context: any AccountContextProtocol, presentation: ChatAccessoryPresentation? = nil, usesHistoryText: Bool = false) {
        self.storyId = storyId
        super.init(context: context, presentation: presentation, drawLine: true, usesHistoryText: usesHistoryText)
        make(message: message)
    }

    private func make(message: Message) {
        guard let peer = message.peers[storyId.peerId] else { return }
        let disabled = presentation.disabledText
        let label = ChatTextSpans(TINY_SPACE + L.chat.replyExpiredStory, color: disabled, font: .normal(.text))
        let icon = ChatTextSpans.embedded(LocalAnimatedSticker.expired_story.monochromeFile, color: disabled, font: .normal(.text))
        setReplyText(header: ChatTextSpans(peer.displayTitle, color: presentation.colors.main, font: .medium(.text)), message: icon.appending(label))
        measureReply()
    }
}
