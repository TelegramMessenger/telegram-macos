import Foundation
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import InputView
import LoomCore
import ChatModeTypes

extension ChatCompactChrome {
    public struct Comments {
        public let messageId: MessageId
        public let widths: [CGFloat]
        public let text: String
        public let titleSize: CGSize
        public let peers: [Peer]
        public let hasUnread: Bool
        public let isLoading: Bool
        public let width: CGFloat
        public let count: Int32

        public static var height: CGFloat { ChatHistoryMetrics.channelCommentsBubbleHeight }

        public func drawn(bubbleMode: Bool, drawBorder: Bool = true) -> ChatLoomDrawnRowChrome.Comments {
            (widths, titleSize, peers, hasUnread, isLoading, drawBorder, bubbleMode, text, width)
        }
    }

    public static func hasComments(_ message: Message, interaction: ChatInteraction, button: Bool?) -> Bool {
        ChatHistoryStatus.shows("commentsVisible", [
            "log": .bool(interaction.isLogInteraction), "root": .bool(isThreadRoot(message, interaction: interaction)),
            "button": button.map(Value.bool) ?? .null, "scheduled": .bool(interaction.mode == .scheduled),
            "eligible": .bool(ChatMessageEligibility.hasChannelCommentButton(for: message, discussionGroupId: interaction.presentation.discussionGroupId))
        ])
    }

    public static func comments(_ message: Message, isLoading: Bool, presentation: TelegramPresentationTheme) -> Comments? {
        guard let peer = message.peers[message.id.peerId] as? TelegramChannel, case let .broadcast(info) = peer.info,
              info.flags.contains(.hasDiscussionGroup) else { return nil }
        var peers: [Peer] = []
        var count: Int32 = 0
        var hasUnread = false
        if let attribute = message.attributes.first(where: { $0 is ReplyThreadMessageAttribute }) as? ReplyThreadMessageAttribute {
            count = attribute.count
            if let maxMessageId = attribute.maxMessageId, let maxReadMessageId = attribute.maxReadMessageId {
                hasUnread = maxReadMessageId < maxMessageId
            }
            peers = message.peers.filter { peerId, _ in attribute.latestUsers.contains(peerId) }.map { $0.1 }
        }
        guard let labels = ChatHistoryStatus.plan("commentsText", ["count": .int(Int(count))]),
              let parts = labels["texts"]?.asList, let title = labels["title"]?.asString else { return nil }
        var widths: [CGFloat] = []
        var height: CGFloat = 0
        for part in parts {
            guard let value = part.asString, !value.isEmpty else { continue }
            guard let text = line(ChatTextSpans(value, color: presentation.colors.accentIcon, font: .normal(ChatBubbleFonts.current.comments)), interactions: TextViewInteractions()) else { return nil }
            widths.append(text.layoutSize.width)
            height = max(height, text.layoutSize.height)
        }
        let icons = presentation.icons
        let facts: Value = [
            "texts": .list(widths.map(ChatLoomDrawnRecord.number)), "peers": .double(Double(peers.count)),
            "icon": .double(Double(icons[.channel_comments_bubble].backingSize.width)),
            "arrow": .double(Double(icons[.channel_comments_bubble_next].backingSize.width)), "unread": .bool(hasUnread),
            "m": ChatHistoryMetrics.current.comments
        ]
        guard let plan = ChatHistoryStatus.plan("comments", facts), let width = plan["width"]?.asFiniteDouble,
              let titleWidth = plan["titleWidth"]?.asFiniteDouble else { return nil }
        return Comments(messageId: message.id, widths: widths, text: title, titleSize: CGSize(width: titleWidth, height: height),
                        peers: peers, hasUnread: hasUnread, isLoading: isLoading, width: width, count: count)
    }

    public static func media(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, chat: Chat?) -> Comments?? {
        guard chat == .channel, hasComments(message, interaction: interaction, button: nil) else { return .some(nil) }
        guard let comments = comments(message, isLoading: entry.additionalData.isThreadLoading, presentation: presentation) else { return nil }
        return comments
    }

    public static func addOverlay(_ comments: Comments, stamp: CGRect, round: Bool, presentation: TelegramPresentationTheme, into chrome: inout ChatLoomDrawnRowChrome) -> Bool {
        guard let plan = ChatHistoryStatus.plan("commentsOverlay", [
            "count": .int(Int(comments.count)), "wallpaper": .bool(presentation.bubbled && presentation.backgroundMode.hasWallpaper)
        ]), let look = ChatHistoryStatus.Look(plan, presentation: presentation), let icon = look.icon("icon") else { return false }
        let iconSize = presentation.chat_comments_overlay.backingSize
        var title: ChatHostSelectableText?
        if let count = plan["count"]?.asString {
            guard let text = line(ChatTextSpans(count, color: look.ink, font: look.font), interactions: TextViewInteractions()) else { return false }
            title = text
        }
        guard let layout = ChatHistoryStatus.plan("commentsOverlayFrames", [
            "stamp": ChatLoomDrawnRecord.rect(stamp), "round": .bool(round), "icon": ChatHistoryStatus.size(iconSize),
            "title": ChatHistoryStatus.size(title?.layoutSize)
        ]), let frame = ChatHistoryStatus.rect(layout["frame"]), ChatLoomDrawnRowChrome.valid(frame),
            let iconFrame = ChatHistoryStatus.rect(layout["icon"]) else { return false }
        if let title, let label = ChatHistoryStatus.rect(layout["label"]) {
            chrome.parts.append(.init(suffix: "co0", text: .init(title, drawingSize: title.layoutSize, origin: label.origin)))
        }
        chrome.overlay = ((frame, icon, presentation.chatServiceItemColor, nil, frame.width / 2), iconFrame.origin, comments.isLoading)
        if comments.isLoading {
            chrome.overlaySpinner = (iconFrame.offsetBy(dx: frame.minX, dy: frame.minY), look.ink)
        }
        chrome.families.insert(.comments)
        return true
    }

    public static func openComments(_ comments: Comments, interaction: ChatInteraction) {
        interaction.openReplyThread(comments.messageId, true, false, .comments(origin: comments.messageId))
    }
}
