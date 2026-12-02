import Cocoa
import ChatHistoryModel
import Localization
import MessageUtils
import Postbox
import PremiumStatusUI
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

protocol ChatCompactListRow: ChatFloatingAvatarRow {
    var listChrome: ChatCompactChrome.List? { get }
}

extension ChatCompactListRow {
    var peer: Peer? { listChrome?.peer }
    var leftInset: CGFloat { ChatCompactRowGeometry.leftInset }
    var nameHide: String? { nil }

    func openInfo() {
        guard let peer, let message else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: message)
    }

    var listStampShift: CGFloat {
        !isBubbled && chatInteraction.presentation.selectionState != nil
            ? ChatCompactRowGeometry.rightInset - ChatCompactChrome.List.selectionInset : 0
    }
}

extension ChatCompactChrome {
    struct List {
        static let selectionInset: CGFloat = 44
        let chat: Chat
        let peer: Peer
        let date: ChatHostSelectableText
        let state: CGImage?
        let read: CGImage?
        let right: ChatCompactRowGeometry.RightFrames
        let channel: Channel?
        let showsAvatar: Bool
        let avatarColumn: Bool
        let author: NSAttributedString?
        let badge: ChatHostSelectableText?
        let badgeBox: NSColor?
        let status: ChatCompactChrome.Header.Status?
        let storyAvatar: Bool
        let incoming: Bool
        var forward: ChatCompactForward.Source?
        var forwardTrailing = false
        var forwardShare = false
        var reply: ChatCompactReply?
        let edit: Edit?
        let paid: Paid?
        private let measured = Measured()

        final class Measured {
            var forward: ChatCompactForward.Header?
            var blockWidth: CGFloat = 0
        }

        var forwardHeader: ChatCompactForward.Header? { measured.forward }
        var share: Bool { channel?.share == true || forwardShare }
        var forwardInset: CGFloat { forward == nil ? 0 : ChatCompactForward.contentInset }
        var forwardTrailingInset: CGFloat { forward != nil && forwardTrailing ? ChatCompactForward.contentInset : 0 }

        mutating func attach(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, showsForward: Bool = true) -> Bool {
            if message.forwardInfo != nil, showsForward {
                guard let source = ChatCompactForward.source(message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming) else { return false }
                forward = source
                forwardTrailing = ChatCompactForward.hasTrailingInset(entry)
            }
            if message.forwardInfo == nil, showsForward, let story = ChatCompactForward.story(message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming) {
                forward = story
            }
            if message.forwardInfo != nil {
                forwardShare = ChatCompactForward.canShare(message, incoming: incoming, interaction: interaction)
            }
            if ChatHistoryReply.hasReference(message) {
                reply = ChatCompactReply(message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: false, hasBubble: false)
            }
            return true
        }

        struct Header {
            let author: TextViewLayout
            let frame: CGRect

            var height: CGFloat { frame.height + 2 }
        }

        var rightSize: CGSize { right.size }

        init?(_ message: Message, itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
              incoming: Bool, read: Bool, allowBot: Bool = false, storyAvatar: Bool = false, delivery: (sending: Bool, failed: Bool) = (false, false),
              group: [Message] = []) {
            let context = interaction.interactionContext
            guard let chat = ChatCompactChrome.chat(message, interaction: interaction, isIncoming: incoming, allowBot: allowBot),
                  let peer = message.chatPeer(context.peerId) else { return nil }

            self.chat = chat
            self.peer = peer
            self.storyAvatar = storyAvatar
            self.incoming = incoming
            self.avatarColumn = ChatCompactChrome.listAvatarColumn(interaction)
            let time = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - context.timeDifference)
            let gray = presentation.colors.grayText
            var dateString = ChatCompactChrome.stampTime(message, group: group, interaction: interaction, date: time)
            if interaction.mode != .scheduled {
                dateString = ChatCompactChrome.botPrefix(message) + dateString
            }
            guard let date = line(.initialize(string: dateString, color: gray, font: .normal(.short)),
                                  interactions: TextViewInteractions()) else { return nil }
            self.date = date
            let icons = presentation.icons
            let botRead = (message.peers[message.id.peerId] as? TelegramUser).map { $0.botInfo != nil && !$0.flags.contains(.isSupport) } ?? false
            let unsent = delivery.sending || delivery.failed
            let state = incoming || unsent || interaction.isLogInteraction ? nil : icons.chatReadMarkOutBubble1
            let read = !incoming && !unsent && !interaction.isLogInteraction && !message.isScheduledMessage && (read || botRead) ? icons.chatReadMarkOutBubble2 : nil
            self.state = state
            self.read = read
            let channel = chat == .channel ? ChatCompactChrome.channel(message, interaction: interaction, presentation: presentation, isIncoming: incoming, isList: true) : nil
            if chat == .channel && channel == nil, message.attributes.contains(where: { $0 is ViewCountMessageAttribute }) { return nil }
            self.channel = channel
            guard let edit = ChatCompactChrome.edit(message, interaction: interaction, presentation: presentation, isIncoming: incoming,
                                                    lead: channel?.rightLead ?? 0, isList: true, group: group) else { return nil }
            self.edit = edit
            guard let paid = ChatCompactChrome.paid(message, presentation: presentation, isIncoming: incoming, lead: edit?.lead ?? channel?.rightLead ?? 0,
                                                    count: max(1, group.count), isList: true) else { return nil }
            self.paid = paid
            let hidesDate = ChatCompactChrome.hidesTimestamp(message, mode: interaction.mode, isIncoming: incoming, isList: true)
            let leading = hidesDate || edit?.label != nil || paid != nil ? paid?.lead ?? edit?.lead ?? channel?.rightLead ?? 0 : 0
            var right = ChatCompactRowGeometry.rightFrames(.init(date: date.layoutSize, state: state?.backingSize, read: read?.backingSize,
                                                                 sending: delivery.sending, failed: delivery.failed ? icons.sentFailed.backingSize : nil, hidesDate: hidesDate),
                                                           isIncoming: incoming, isList: true, leading: leading)
            if let channel, edit?.label == nil, paid == nil, !hidesDate {
                right.date = right.date?.offsetBy(dx: channel.rightLead, dy: 0)
                right.width += channel.rightLead
            }
            self.right = right

            switch itemType {
            case let .Full(rank, rankType, header):
                showsAvatar = !interaction.assistantLayout
                let titlePeer = chat == .channel ? message.peers[message.id.peerId] ?? peer : peer
                let namesAuthor = !interaction.assistantLayout || interaction.mode.customChatContents?.showsAuthor(message) == true
                if header == .normal, namesAuthor, !titlePeer.displayTitle.isEmpty {
                    let color = presentation.colors.parent.isMonochrome ? presentation.chat.textColor(incoming, false)
                        : titlePeer.namePeerColor.map { context.peerNameColors.get($0).main } ?? presentation.chat.linkColor(incoming, false)
                    let name = NSMutableAttributedString()
                    let range = name.append(string: titlePeer.displayTitle, color: color, font: .medium(.text))
                    name.addAttribute(.link, value: ChatHistoryLink.peerInfo(link: "", peerId: titlePeer.id, action: nil, openChat: titlePeer.isChannel,
                                                                          postId: nil, callback: interaction.openInfo), range: range)
                    if message.hasInlineAttribute, message.forwardInfo?.psaType == nil, let bot = message.inlinePeer, let address = bot.username {
                        _ = name.append(string: " ")
                        _ = name.append(string: "\(L.chat.messageVia) ", color: gray, font: .medium(.text))
                        let botRange = name.append(string: "@" + address, color: presentation.chat.linkColor(incoming, false), font: .medium(.text))
                        name.addAttribute(.link, value: LinkHooks.shared.callbackLink("@" + address, { [weak interaction] parameter in
                            interaction?.updateInput(with: parameter + " ")
                        }), range: botRange)
                    }
                    author = name
                    status = chat == .group ? ChatCompactChrome.authorStatus(titlePeer, message: message, color: color) : nil
                    if let rank {
                        let color: NSColor
                        switch rankType {
                        case .owner: color = premiumGradient[1]
                        case .admin: color = presentation.colors.greenUI
                        case .none: color = gray
                        }
                        badge = line(.initialize(string: " " + rank, color: color, font: .normal(.short)), interactions: TextViewInteractions())
                        badgeBox = rankType == .none ? nil : color
                    } else if ChatHistoryRowActions.authorIsChannel(message: message, account: context.account) {
                        badge = line(.initialize(string: " " + L.chat.channelBadge, color: gray, font: .normal(.short)), interactions: TextViewInteractions())
                        badgeBox = nil
                    } else {
                        badge = nil
                        badgeBox = nil
                    }
                } else {
                    author = nil
                    badge = nil
                    badgeBox = nil
                    status = nil
                }
            case .Short:
                showsAvatar = false
                author = nil
                badge = nil
                badgeBox = nil
                status = nil
            }
        }

        func blockWidth(_ width: CGFloat) -> CGFloat {
            ChatCompactRowGeometry.listBlockWidth(rowWidth: width, rightWidth: showsAvatar && right.date != nil ? date.layoutSize.width : right.width, avatarColumn: avatarColumn) - forwardInset - forwardTrailingInset
        }

        func header(width: CGFloat) -> Header? {
            measured.blockWidth = width
            measured.forward = ChatCompactForward.measure(forward, blockWidth: width)
            guard let author else { return nil }
            let layout = TextViewLayout(author, maximumNumberOfLines: 1, truncationType: .end, alignment: .left)
            layout.mayItems = false
            layout.interactions = LinkHooks.shared.globalLinkExecutor()
            layout.measure(width: max(1, width - right.width - (badge?.layoutSize.width ?? 0) - (status?.size.width ?? 0)))
            return Header(author: layout, frame: CGRect(origin: CGPoint(x: ChatCompactRowGeometry.listLeftInset(avatarColumn: avatarColumn), y: ChatCompactRowGeometry.listTopOffset),
                                                        size: layout.layoutSize))
        }

        func contentFrame(size: CGSize, header: Header?, media: Bool = false) -> CGRect {
            let forwardHeight = measured.forward?.height ?? 0
            var top = ChatCompactRowGeometry.listTopOffset + (header?.height ?? 0) + forwardHeight
            if let reply {
                reply.measureList(blockWidth: measured.blockWidth, contentWidth: size.width)
                top += reply.contentInset + (media && header != nil ? ChatHistoryMetrics.defaultContentInnerInset - 2 : 0)
            }
            let frame = CGRect(origin: CGPoint(x: ChatCompactRowGeometry.listLeftInset(avatarColumn: avatarColumn) + forwardInset, y: top), size: size)
            reply?.place(content: frame, incoming: incoming, bubbled: false, headerHeight: (header?.frame.height ?? 0) + forwardHeight,
                         top: ChatCompactRowGeometry.listTopOffset)
            return frame
        }

        func stamp(width: CGFloat) -> CGRect {
            CGRect(x: width - right.width - ChatCompactRowGeometry.rightInset, y: ChatCompactRowGeometry.listTopOffset,
                   width: right.width, height: rightSize.height)
        }

        func height(content: CGRect, extra: CGFloat = 0) -> CGFloat {
            max(rightSize.height + 8, content.maxY + ChatCompactRowGeometry.listTopOffset + extra)
        }

        func drawing(row: any ChatCompactListRow, header: Header?, stamp: CGRect) -> ChatLoomDrawnRowChrome {
            var chrome = ChatLoomDrawnRowChrome()
            chrome.account = row.context.account
            chrome.stamp = stamp
            chrome.families.insert(.listMode)
            ChatCompactChrome.Delivery.make(sending: right.sending?.offsetBy(dx: stamp.minX, dy: stamp.minY),
                                            failed: right.failed?.offsetBy(dx: stamp.minX, dy: stamp.minY),
                                            clock: ChatLoomDrawnRowChrome.clockIcons(row.presentation, bubbled: false, incoming: false),
                                            presentation: row.presentation)?.append(to: &chrome)
            if let header {
                chrome.parts.append(.init(suffix: "ln", text: .init(header.author, drawingSize: header.frame.size, origin: header.frame.origin)))
                chrome.regions.append((.senderName, header.frame))
                chrome.families.insert(.links)
                if let status {
                    _ = ChatCompactTextItem.addStatus(status, frame: CGRect(origin: CGPoint(x: header.frame.maxX + 1, y: header.frame.minY), size: status.size), message: row.message, to: &chrome)
                }
                if let badge {
                    let origin = CGPoint(x: header.frame.maxX + ChatRowGeometry.listAdminBadgeSpacing(statusWidth: status?.size.width ?? 0),
                                         y: ChatCompactRowGeometry.listTopOffset + 1)
                    if let badgeBox {
                        let padding = ChatRowGeometry.adminBadgePadding
                        let frame = CGRect(x: origin.x - padding.left, y: origin.y - padding.top,
                                           width: badge.layoutSize.width + padding.left + padding.right,
                                           height: badge.layoutSize.height + padding.top + padding.bottom)
                        chrome.boxes.append(.init(frame: frame, color: badgeBox.withAlphaComponent(0.2), radius: frame.height / 2, bar: nil))
                    }
                    chrome.parts.append(.init(suffix: "lb", text: .init(badge, drawingSize: badge.layoutSize, origin: origin)))
                    if row.chatInteraction.peer is TelegramChannel {
                        chrome.regions.append((.adminBadge, CGRect(origin: origin, size: badge.layoutSize)))
                    }
                }
            }
            if let forward = measured.forward, let message = row.message {
                forward.append(message: message, authorHeight: header?.frame.height, bubble: .zero, rowHeight: row.height,
                               incoming: incoming, suffix: "lf", to: &chrome)
            }
            if showsAvatar {
                let frame = ChatRowGeometry.avatarFrame(leftInset: row.leftInset, rowHeight: row.height, isBubbled: false)
                if ChatCompactChrome.hostsListAvatar(peer, hasStories: storyAvatar) {
                    chrome.media.append(.init(kind: "avatar", frame: frame))
                } else {
                    chrome.avatars.append(.init(peer: peer, message: row.message, name: ChatLoomDrawnChromeAvatars.name(peer, message: row.message),
                                               frame: frame, border: 0, borderColor: nil))
                }
                chrome.regions.append((.avatar, frame))
                chrome.families.insert(.avatars)
            }
            if let edit, let label = edit.label, let frame = edit.frame {
                chrome.parts.append(.init(suffix: "le", text: .init(label, drawingSize: label.layoutSize, origin: frame.origin.offsetBy(dx: stamp.minX, dy: stamp.minY))))
                chrome.families.insert(.status)
            }
            if let paid {
                chrome.parts.append(.init(suffix: "$", text: .init(paid.count, drawingSize: paid.count.layoutSize,
                                                                  origin: paid.countFrame.origin.offsetBy(dx: stamp.minX, dy: stamp.minY))))
                chrome.marks.append(.init(image: paid.icon, frame: paid.iconFrame.offsetBy(dx: stamp.minX, dy: stamp.minY)))
                chrome.families.insert(.status)
            }
            if let channel {
                chrome.marks.append(.init(image: channel.viewsIcon, frame: channel.viewsImageFrame.offsetBy(dx: stamp.minX, dy: stamp.minY)))
                chrome.parts.append(.init(suffix: "lv", text: .init(channel.views, drawingSize: channel.viewsFrame.size,
                                                                  origin: channel.viewsFrame.origin.offsetBy(dx: stamp.minX, dy: stamp.minY))))
                if let signature = channel.signature, let frame = channel.signatureFrame {
                    chrome.parts.append(.init(suffix: "lp", text: .init(signature, drawingSize: frame.size,
                                                                      origin: frame.origin.offsetBy(dx: stamp.minX, dy: stamp.minY))))
                }
                chrome.families.insert(.status)
            }
            if row.isSharable {
                let presentation = row.presentation
                let side = floorToScreenPixels(presentation.scaleFactor, (26 + 4) * 1.05)
                let frame = CGRect(x: row.width - 20 - (29 + 4) * 1.05, y: stamp.maxY, width: side, height: side)
                let wallpaper = presentation.backgroundMode.hasWallpaper
                chrome.share = .init(frame: frame,
                                     icon: wallpaper ? presentation.chat.chat_share_bubble(theme: presentation) : presentation.icons.chat_share_message,
                                     fill: wallpaper ? presentation.chatServiceItemColor : nil, blur: nil, radius: side / 2)
                chrome.regions.append((.share, frame))
                chrome.families.insert(.share)
            }
            if let media = row as? ChatCompactMediaChromeRow, let comments = media.compactComments {
                let height = Comments.height
                let content = media.chromeContent
                let frame = CGRect(x: content.minX, y: row.height - 2 - height, width: max(content.width, comments.width + 10), height: height)
                _ = chrome.addComments(comments.drawn(bubbleMode: false), frame: frame)
            }
            return chrome
        }
    }
}
