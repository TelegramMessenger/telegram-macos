import Cocoa
import ChatHistoryModel
import Localization
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit

extension ChatCompactChrome {
    struct Comments {
        let messageId: MessageId
        let titles: [ChatHostSelectableText]
        let titleSize: CGSize
        let peers: [Peer]
        let hasUnread: Bool
        let isLoading: Bool
        let width: CGFloat
        let count: Int32

        static let height = ChatHistoryMetrics.channelCommentsBubbleHeight

        var accessibilityLabel: String {
            titles.map(\.attributedString.string).joined()
        }

        var drawn: ChatLoomDrawnRowChrome.Comments {
            drawn(bubbleMode: true)
        }

        func drawn(bubbleMode: Bool, drawBorder: Bool = true) -> ChatLoomDrawnRowChrome.Comments {
            ChatLoomDrawnRowChrome.Comments(titles: titles, titleSize: titleSize, peers: peers, hasUnread: hasUnread, isLoading: isLoading,
                                            drawBorder: drawBorder, bubbleMode: bubbleMode, text: titles.map(\.attributedString.string).joined())
        }
    }

    static func hasComments(_ message: Message, interaction: ChatInteraction, button: Bool?) -> Bool {
        guard !interaction.isLogInteraction, !isThreadRoot(message, interaction: interaction) else { return false }
        if let button { return button }
        guard interaction.mode != .scheduled else { return false }
        return ChatMessageEligibility.hasChannelCommentButton(for: message, discussionGroupId: interaction.presentation.discussionGroupId)
    }

    static func comments(_ message: Message, isLoading: Bool, presentation: TelegramPresentationTheme) -> Comments? {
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
        var parts: [String] = []
        if count == 0 {
            parts = [L.channel.commentsLeaveComment]
        } else {
            let text = L.channel.commentsCount(Int(count))
            let pretty = Int(count).formattedWithSeparator
            let replaced = text.replacingOccurrences(of: "\(count)", with: pretty) as NSString
            let range = replaced.range(of: pretty)
            if range.location != NSNotFound {
                parts.append(replaced.substring(to: range.location))
                for index in 0 ..< range.length {
                    parts.append(replaced.substring(with: NSMakeRange(range.location + index, 1)))
                }
                parts.append(replaced.substring(from: range.upperBound))
            } else {
                parts.append(replaced as String)
            }
        }
        var titles: [ChatHostSelectableText] = []
        var size = CGSize.zero
        var available: CGFloat = 200
        for part in parts where !part.isEmpty {
            guard let text = line(.initialize(string: part, color: presentation.colors.accentIcon, font: .normal(.title)), interactions: TextViewInteractions()),
                  text.layoutSize.width <= available else { return nil }
            titles.append(text)
            available -= max(text.layoutSize.width, 4) - 2
            size.width += max(text.layoutSize.width, 4)
            size.height = max(size.height, text.layoutSize.height)
        }
        guard size.width > 0 else { return nil }
        let icons = presentation.icons
        var width = size.width + 6 * 4 + 13
        if peers.isEmpty {
            width += icons.channel_comments_bubble.backingSize.width + 2
        } else if peers.count == 1 {
            width += 24
        } else {
            width += 22 + 22 * CGFloat(peers.count - 1)
        }
        width += icons.channel_comments_bubble_next.backingSize.width
        if hasUnread { width += 10 }
        return Comments(messageId: message.id, titles: titles, titleSize: size, peers: peers, hasUnread: hasUnread, isLoading: isLoading, width: width, count: count)
    }

    static func media(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, chat: Chat?) -> Comments?? {
        guard chat == .channel, hasComments(message, interaction: interaction, button: nil) else { return .some(nil) }
        guard let comments = comments(message, isLoading: entry.additionalData.isThreadLoading, presentation: presentation) else { return nil }
        return comments
    }

    static func addOverlay(_ comments: Comments, stamp: CGRect, round: Bool, presentation: TelegramPresentationTheme, into chrome: inout ChatLoomDrawnRowChrome) -> Bool {
        let wallpaper = presentation.bubbled && presentation.backgroundMode.hasWallpaper
        let iconSize = presentation.chat_comments_overlay.backingSize
        var title: ChatHostSelectableText?
        if comments.count > 0 {
            let color = wallpaper ? presentation.chatServiceItemTextColor : presentation.colors.accent
            guard let text = line(.initialize(string: Int(comments.count).prettyNumber, color: color, font: .normal(.short)), interactions: TextViewInteractions()) else { return false }
            title = text
        }
        var size = CGSize(width: 31, height: 31)
        if let title {
            size.width = max(title.layoutSize.width + 10, 31)
            size.height = max(iconSize.height + title.layoutSize.height + 16, size.width)
        }
        let origin = round ? CGPoint(x: stamp.maxX + 12, y: stamp.minY - size.height - 23) : CGPoint(x: stamp.maxX + 19, y: stamp.minY - size.height - 15)
        let frame = CGRect(origin: origin, size: size)
        guard ChatLoomDrawnRowChrome.valid(frame) else { return false }
        let bounds = CGRect(origin: .zero, size: size)
        var iconFrame = bounds.focus(iconSize)
        if let title {
            iconFrame.origin.y = 5
            var titleFrame = bounds.focus(title.layoutSize)
            titleFrame.origin.y = iconFrame.maxY + 2
            let titleOrigin = CGPoint(x: frame.minX + titleFrame.minX, y: frame.minY + titleFrame.minY)
            chrome.parts.append(ChatLoomTextBubble.Part(suffix: "co0", text: ChatLoomTextBubble.Text(title, drawingSize: title.layoutSize, origin: titleOrigin)))
        }
        let icon = wallpaper ? presentation.chat_comments_overlay : presentation.icons.channel_comments_overlay
        chrome.overlay = .init(button: .init(frame: frame, icon: icon, fill: presentation.chatServiceItemColor, blur: nil, radius: min(size.width, size.height) / 2),
                               iconOrigin: iconFrame.origin, loading: comments.isLoading)
        if comments.isLoading {
            chrome.overlaySpinner = .init(frame: iconFrame.offsetBy(dx: frame.minX, dy: frame.minY),
                                          color: wallpaper ? presentation.chatServiceItemTextColor : presentation.colors.accent)
        }
        chrome.regions.append((.commentsOverlay, frame))
        chrome.families.insert(.comments)
        return true
    }

    static func openComments(_ comments: Comments, interaction: ChatInteraction) {
        interaction.openReplyThread(comments.messageId, true, false, .comments(origin: comments.messageId))
    }
}
