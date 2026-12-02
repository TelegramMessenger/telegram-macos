import Cocoa
import ChatHistoryModel
import HostedRows
import Localization
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TGUIKit

final class ChatCompactStoryMentionItem: ChatCompactServiceCardItem {
    static let mediaSide: CGFloat = 74
    static let ringSide: CGFloat = 80
    static let textWidth: CGFloat = 140
    static let openRegion = "open"

    let story: TelegramMediaStory
    let storyItem: Stories.StoredItem
    let peer: PeerReference
    let author: Peer
    let isLoading: Bool
    let info: TextViewLayout
    let ring: Ring?

    enum Ring: Equatable {
        case unseen
        case seen
    }

    static func ring(for item: Stories.StoredItem, readMaxId: Int32?, isIncoming: Bool, isLoading: Bool, now: Int32) -> Ring? {
        guard !isLoading, item.expirationTimestamp > now, let readMaxId else { return nil }
        return readMaxId < item.id && isIncoming ? .unseen : .seen
    }

    private static var ringImages: [String: CGImage] = [:]

    static func ringImage(_ ring: Ring, presentation: TelegramPresentationTheme) -> CGImage? {
        let key = "\(ring)|\(presentation.colors.isDark)|\(presentation.colors.grayText.argb)|\(System.backingScale)"
        if let cached = ringImages[key] { return cached }
        let line: CGFloat = 1.5
        let side = ringSide
        let image = generateImage(NSMakeSize(side, side), contextGenerator: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: line / 2, dy: line / 2)
            switch ring {
            case .seen:
                context.setStrokeColor((presentation.colors.isDark ? presentation.colors.grayText.withAlphaComponent(0.5) : NSColor(rgb: 0xD8D8E1)).cgColor)
                context.setLineWidth(line)
                context.strokeEllipse(in: rect)
            case .unseen:
                context.setLineWidth(line)
                context.addEllipse(in: rect)
                context.replacePathWithStrokedPath()
                context.clip()
                let colors = [NSColor(rgb: 0x34C76F).cgColor, NSColor(rgb: 0x3DA1FD).cgColor] as CFArray
                if let gradient = CGGradient(colorsSpace: deviceColorSpace, colors: colors, locations: [0, 1]) {
                    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: 0, y: 0), options: [])
                }
            }
        }, scale: System.backingScale)
        if let image {
            if ringImages.count >= 16 { ringImages.removeAll(keepingCapacity: true) }
            ringImages[key] = image
        }
        return image
    }

    static func isLoading(_ message: Message, story: TelegramMediaStory, context: any AccountContextProtocol) -> Bool {
        message.associatedStories[story.storyId] == nil && context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: message.id)
    }

    static func makeMention(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                            channelCommentButton: Bool? = nil) -> ChatCompactStoryMentionItem? {
        guard case let .MessageEntry(message, _, _, renderType, _, _, _) = entry, message.media.count == 1,
              let story = message.media.first as? TelegramMediaStory, story.isMention,
              renderType == .bubble || renderType == .list,
              message.forwardInfo == nil, message.adAttribute == nil, message.htmlBubbleState == nil,
              !message.flags.contains(.Unsent), !message.flags.contains(.Failed),
              message.activeEphemeralReplacementMessage == nil, message.scheduleRepeatPeriod == nil,
              !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        let context = interaction.interactionContext
        let loading = isLoading(message, story: story, context: context)
        if message.isExpiredStory && !loading { return nil }
        let stored: Stories.StoredItem
        if let found = message.associatedStories[story.storyId]?.get(Stories.StoredItem.self) {
            stored = found
        } else if loading {
            stored = .placeholder(Stories.Placeholder(id: story.storyId.id, timestamp: message.timestamp, expirationTimestamp: Int32.max, isCloseFriends: false, isLiveItem: false))
        } else {
            return nil
        }
        guard let author = message.author, let peer = PeerReference(author) else { return nil }
        let isIncoming = message.isIncoming(context.account, renderType == .bubble)
        let text = ChatLoomHistoryServiceItem.storyMentionText(message, isIncoming: isIncoming, isLoading: loading)
        let info = TextViewLayout(.initialize(string: text, color: presentation.chatServiceItemTextColor, font: .normal(presentation.fontSize)), alignment: .center)
        info.measure(width: textWidth)
        let ring = ring(for: stored, readMaxId: entry.additionalData.storyReadMaxId, isIncoming: isIncoming, isLoading: loading, now: context.timestamp)
        return ChatCompactStoryMentionItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, story: story, storyItem: stored,
                                           peer: peer, author: author, isLoading: loading, info: info, ring: ring, channelCommentButton: channelCommentButton)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
                 story: TelegramMediaStory, storyItem: Stories.StoredItem, peer: PeerReference, author: Peer, isLoading: Bool, info: TextViewLayout, ring: Ring?,
                 channelCommentButton: Bool?) {
        self.story = story
        self.storyItem = storyItem
        self.peer = peer
        self.author = author
        self.isLoading = isLoading
        self.info = info
        self.ring = ring
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, message: message, header: nil, channelCommentButton: channelCommentButton)
    }

    override var cardHeight: CGFloat { 10 + Self.ringSide + 10 + info.layoutSize.height + 10 }

    override var accessibilityLabel: String? { isLoading ? L.messages.replyLoadingLoading : info.attributedString.string }

    func open() -> Bool {
        guard !isLoading, let message else { return false }
        chatInteraction.openStory(message.id, story.storyId)
        return true
    }

    private func mediaSource(frame: CGRect) -> String? {
        guard case let .item(item) = storyItem else { return nil }
        let account = context.account
        if item.isForwardingDisabled {
            return ChatLoomDrawnRichImages.avatar(author, token: "story_\(author.id.toInt64())_\(story.storyId.id)", font: .avatar(.title))
        }
        guard let media = item.media else { return nil }
        let side = Self.mediaSide
        let corners = ImageCorners(radius: side / 2)
        let id = item.id
        let peer = self.peer
        if let image = media as? TelegramMediaImage {
            let size = image.representations.last?.dimensions.size ?? NSMakeSize(side, side)
            let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: NSMakeSize(side, side), intrinsicInsets: NSEdgeInsets())
            let token = "storyMention:\(story.storyId.peerId.toInt64())_\(id):\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
            let reference = ImageMediaReference.story(peer: peer, id: id, media: image)
            return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { scale in
                chatMessagePhoto(account: account, imageReference: reference, scale: scale, synchronousLoad: false)
            }, arguments: arguments))
        }
        if let file = media as? TelegramMediaFile {
            let size = file.dimensions?.size ?? NSMakeSize(side, side)
            let arguments = TransformImageArguments(corners: corners, imageSize: size, boundingSize: NSMakeSize(side, side), intrinsicInsets: NSEdgeInsets())
            let token = "storyMention:\(story.storyId.peerId.toInt64())_\(id):\(ChatLoomDrawnWebpage.argumentsToken(arguments))"
            let reference = FileMediaReference.story(peer: peer, id: id, media: file)
            return ChatLoomDrawnWebpage.store(ChatLoomDrawnWebpage.imagePrefix + token, .transform(signal: { scale in
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }, arguments: arguments))
        }
        return nil
    }

    override func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
        guard width.isFinite, width > 0 else { return nil }
        var card = ChatLoomDrawnCard(kind: .story, families: .serviceCards)
        card.open("row", frame: CGRect(x: 0, y: 0, width: width, height: height))
        let frame = cardFrame(rowWidth: width)
        guard ChatLoomDrawnCard.valid(frame) else { return nil }
        card.open(ChatLoomDrawnCard.Kind.story.rawValue, frame: frame, radius: 20, clips: true, appears: false)
        ChatLoomDrawnCard.cardBackground(blur: shouldBlurService, presentation: presentation, size: frame.size, into: &card)
        let side = Self.mediaSide
        let media = CGRect(x: floor((frame.width - side) / 2), y: 10 + (Self.ringSide - side) / 2, width: side, height: side)
        if let ring, let image = Self.ringImage(ring, presentation: presentation) {
            card.add(.picture(image, CGRect(x: floor((frame.width - Self.ringSide) / 2), y: 10, width: Self.ringSide, height: Self.ringSide), flipped: false))
        }
        if isLoading {
            card.add(.shimmer(media, background: presentation.colors.grayForeground, radius: side / 2))
        } else if let source = mediaSource(frame: media) {
            card.add(.imageSource(source, media))
        }
        guard let textSize = ChatLoomDrawnCard.measured(info) else { return nil }
        let textOrigin = CGPoint(x: floor((frame.width - Self.textWidth) / 2), y: 10 + Self.ringSide + 10)
        guard ChatLoomDrawnCard.valid(CGRect(origin: textOrigin, size: textSize)) else { return nil }
        card.add(.text(info, textOrigin))
        if !isLoading {
            let area = CGRect(origin: .zero, size: frame.size)
            card.add(.tap(area, Self.openRegion))
            card.region(Self.openRegion, area)
        }
        return card
    }
}
