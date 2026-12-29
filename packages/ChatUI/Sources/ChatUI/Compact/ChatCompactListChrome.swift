import Foundation
import ChatCore
import ChatHistoryModel
import LoomCore
import LoomUI
import ChatModeTypes
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices; import FoundationUtils
import InputView

protocol ChatCompactListRow: ChatFloatingAvatarRow {
    var listChrome: ChatCompactChrome.List? { get }
}

extension ChatCompactListRow {
    var listStampShift: CGFloat {
        !isBubbled && chatInteraction.presentation.selectionState != nil
            ? ChatCompactRowGeometry.rightInset - ChatCompactChrome.List.selectionInset : 0
    }
}

extension ChatCompactChrome {
    struct List {
        static let selectionInset: CGFloat = 44
        let chat: Chat
        let peer: EngineRawPeer
        let date: ChatHostSelectableText
        let state: LoomPixelImage?
        let read: LoomPixelImage?
        let look: ChatHistoryStatus.Look
        let right: ChatCompactRowGeometry.RightFrames
        let channel: Channel?
        let showsAvatar: Bool
        let avatarColumn: Bool
        let author: ChatTextSpans?
        let badge: ChatHostSelectableText?
        let badgeBox: PlatformColor?
        let status: ChatCompactChrome.Header.Status?
        let storyAvatar: Bool
        let incoming: Bool
        var forward: ChatCompactForward.Source?
        var forwardTrailing = false
        var forwardShare = false
        var leadingInset: CGFloat = 0
        var reply: ChatCompactReply?
        let marks: Stamp
        private let measured = Measured()

        final class Measured {
            var forward: ChatCompactForward.Header?
            var blockWidth: CGFloat = 0
        }

        var forwardHeader: ChatCompactForward.Header? { measured.forward }
        var share: Bool { channel?.share == true || forwardShare }
        var forwardInset: CGFloat { forward == nil ? 0 : ChatCompactForward.contentInset }
        var forwardTrailingInset: CGFloat { forward != nil && forwardTrailing ? ChatCompactForward.contentInset : 0 }

        mutating func attach(_ message: EngineRawMessage, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, showsForward: Bool = true) -> Bool {
            leadingInset = ChatCompactRowGeometry.monoforumLeadingInset(vertical: entry.additionalData.monoforumState == .vertical, isIncoming: incoming, isList: true)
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
            if ChatHistoryReply.hasReference(message.attributes) {
                reply = ChatCompactReply(EngineMessage(message), entry: entry, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: false, hasBubble: false)
            }
            return true
        }

        struct Header {
            let author: ChatHostSelectableText
            let frame: CGRect
        }

        var rightSize: CGSize { right.size }

        init?(_ message: EngineRawMessage, itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
              entry: ChatHistoryEntry, incoming: Bool, read: Bool, delivery: (sending: Bool, failed: Bool) = (false, false),
              group: [EngineRawMessage] = [], pins: Bool = false) {
            let context = interaction.interactionContext
            guard let chat = ChatCompactChrome.chat(message, interaction: interaction),
                  let peer = message.chatPeer(context.peerId) else { return nil }

            self.chat = chat
            self.peer = peer
            storyAvatar = entry.additionalData.authorStoryStats != nil
            self.incoming = incoming
            self.avatarColumn = ChatCompactChrome.listAvatarColumn(interaction)
            let time = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - context.timeDifference)
            let gray = presentation.colors.grayText
            let peerUser = message.peers[message.id.peerId] as? TelegramUser
            let inlineAttribute = message.inlineBotAttribute
            let inlineBot = inlineAttribute.flatMap { attribute in attribute.peerId.flatMap { message.peers[$0] } }
            let labels: Value = [
                "date": .string(ChatCompactChrome.stampTime(message, group: group, interaction: interaction, date: time)),
                "scheduledMode": .bool(interaction.mode == .scheduled), "scheduledMessage": .bool(message.isScheduledMessage),
                "inlineBot": inlineBot.map { .string($0.displayTitle) } ?? .null,
                "inlineTitle": inlineAttribute?.title.map(Value.string) ?? .null,
                "incoming": .bool(incoming), "sending": .bool(delivery.sending), "failed": .bool(delivery.failed),
                "log": .bool(interaction.isLogInteraction), "read": .bool(read),
                "bot": .bool(peerUser?.botInfo != nil), "support": .bool(peerUser?.flags.contains(.isSupport) == true)
            ]
            guard let plan = ChatHistoryStatus.plan("labels", labels), let look = ChatHistoryStatus.Look(plan, presentation: presentation),
                  let dateString = plan["date"]?.asString,
                  let date = line(ChatTextSpans(dateString, color: look.ink, font: look.font),
                                  interactions: TextViewInteractions()) else { return nil }
            self.date = date
            self.look = look
            let state = plan["sent"]?.isTruthy == true ? look.icon("stateIcon") : nil
            let read = plan["read"]?.isTruthy == true ? look.icon("readIcon") : nil
            self.state = state
            self.read = read
            let channel = chat == .channel ? ChatCompactChrome.channel(message, interaction: interaction, presentation: presentation, isIncoming: incoming, isList: true) : nil
            if chat == .channel && channel == nil, message.attributes.contains(where: { $0 is ViewCountMessageAttribute }) { return nil }
            self.channel = channel
            marks = Stamp(group.isEmpty ? [message] : group, entry: entry, channel: channel, interaction: interaction, look: look, pins: pins)
            right = ChatCompactRowGeometry.rightFrames(.init(date: date.layoutSize, state: state?.backingSize, read: read?.backingSize, sending: delivery.sending,
                                                             failed: delivery.failed ? look.icon("failedIcon")?.backingSize : nil,
                                                             hidesDate: ChatCompactChrome.hidesTimestamp(message, mode: interaction.mode, isIncoming: incoming, isList: true)),
                                                       isIncoming: incoming, isList: true, leading: marks.lead)

            switch itemType {
            case let .Full(rank, rankType, header):
                showsAvatar = !interaction.assistantLayout
                let titlePeer = chat == .channel ? message.peers[message.id.peerId] ?? peer : peer
                if header == .normal, ChatCompactChrome.showsAuthor(message, title: titlePeer.displayTitle, interaction: interaction) {
                    let color = ChatCompactChrome.authorColor(titlePeer, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: false)
                    let name = ChatTextSpans.Segment(titlePeer.displayTitle, link: inAppLink.peerInfo(link: "", peerId: titlePeer.id, action: nil,
                                                                                             openChat: titlePeer.isChannel, postId: nil, callback: interaction.openInfo))
                    let via = ChatCompactChrome.viaBot(message, interaction: interaction, presentation: presentation, isIncoming: incoming, isList: true)
                    author = ChatTextSpans(segments: [name] + (via.map { [ChatTextSpans.Segment(" ", font: .normal(.text))] + $0 } ?? []), color: color, font: .medium(.text))
                    status = chat == .group ? ChatCompactChrome.authorStatus(titlePeer, message: message, color: color) : nil
                    if let rank {
                        let color = ChatCompactChrome.rankColor(rankType, presentation: presentation, fallback: gray)
                        badge = ChatCompactChrome.rankBadge(rank, color: color)
                        badgeBox = badge == nil || rankType == .none ? nil : color
                    } else if ChatHistoryRowActions.authorIsChannel(message: message, account: context.account) {
                        badge = line(ChatTextSpans(" " + L.chat.channelBadge, color: gray, font: .normal(.short)), interactions: TextViewInteractions())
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
            ChatCompactRowGeometry.block(width, list: true, avatarColumn: avatarColumn, chrome: .init(forwardInset: leadingInset + forwardInset, forwardTrailingInset: forwardTrailingInset),
                                         right: showsAvatar && right.date != nil ? date.layoutSize.width : right.width)
        }

        func header(width: CGFloat) -> Header? {
            measured.blockWidth = width
            measured.forward = ChatCompactForward.measure(forward, blockWidth: width, leadingInset: leadingInset)
            guard let author else { return nil }
            let limit = max(1, width - right.width - (badge?.layoutSize.width ?? 0) - (status?.size.width ?? 0))
            guard let label = ChatHostSelectableText(author, width: limit, lines: 1, mode: .textView, interactions: LinkHooks.globalLinkExecutor()) else { return nil }
            return Header(author: label, frame: CGRect(origin: CGPoint(x: ChatCompactRowGeometry.listLeftInset(avatarColumn: avatarColumn) + leadingInset, y: ChatCompactRowGeometry.listTopOffset),
                                                        size: label.layoutSize))
        }

        private func listFacts(width: CGFloat) -> LoomRecord {
            ["width": .double(width), "right": ChatHistoryStatus.size(rightSize),
             "top": .double(ChatCompactRowGeometry.listTopOffset), "trailing": .double(ChatCompactRowGeometry.rightInset)]
        }

        func contentPlan(size: CGSize, header: Header?, media: Bool, width: CGFloat = 0, details: LoomRecord? = nil) -> LoomRecord {
            reply?.measureList(blockWidth: measured.blockWidth, contentWidth: size.width)
            var facts = listFacts(width: width)
            facts["m"] = ChatHistoryMetrics.current.mediaLayout
            facts["x"] = .double(ChatCompactRowGeometry.listLeftInset(avatarColumn: avatarColumn) + leadingInset + forwardInset)
            facts["size"] = ChatHistoryStatus.size(size)
            facts["media"] = .bool(media)
            facts["author"] = header.map { .double($0.frame.height) } ?? .null
            facts["forward"] = .double(Double(measured.forward?.height ?? 0))
            facts["reply"] = reply.map { .double($0.contentInset) } ?? .null
            if let details { facts = facts.merging(details) }
            let plan = ChatHistoryStatus.plan(details == nil ? "listContent" : "listMediaRow", .record(facts)) ?? LoomRecord()
            if let reply, let frame = ChatHistoryStatus.rect(plan["frame"]) {
                reply.place(content: frame, incoming: incoming, bubbled: false, headerHeight: plan["header"]?.asFiniteDouble ?? 0,
                            top: ChatCompactRowGeometry.listTopOffset)
            }
            return plan
        }

        func contentFrame(size: CGSize, header: Header?, media: Bool = false) -> CGRect {
            ChatHistoryStatus.rect(contentPlan(size: size, header: header, media: media)["frame"]) ?? .zero
        }

        func stamp(width: CGFloat) -> CGRect {
            ChatHistoryStatus.rect(ChatHistoryStatus.plan("listStamp", .record(listFacts(width: width)))?["frame"]) ?? .zero
        }

        func height(content: CGRect, extra: CGFloat = 0) -> CGFloat {
            var facts = listFacts(width: 0)
            facts["bottom"] = .double(content.maxY)
            facts["extra"] = .double(extra)
            return ChatHistoryStatus.plan("listHeight", .record(facts))?["height"]?.asFiniteDouble ?? 0
        }

        func drawing(row: any ChatCompactListRow, header: Header?, stamp: CGRect) -> ChatLoomDrawnRowChrome {
            var chrome = ChatLoomDrawnRowChrome(families: [.listMode], account: row.context.account, stamp: stamp)
            ChatCompactChrome.Delivery.make(right, stamp: stamp, look: look)?.append(to: &chrome)
            if let header, let ink = ChatCompactChrome.listHeaderInk(author: header.frame, status: status?.size,
                                                                      badge: badge?.layoutSize, badgeBackground: badgeBox != nil) {
                if let name = ink.name { chrome.parts.append(.init(suffix: "ln", text: .init(header.author, drawingSize: name.size, origin: name.origin), region: .senderName)) }
                chrome.families.insert(.links)
                if let status, let frame = ink.status {
                    _ = ChatCompactRowHelpers.addStatus(status, frame: frame, message: row.message, to: &chrome)
                }
                if let badge, let frame = ink.badge {
                    if let color = badgeBox, let outline = ink.outline, let radius = ink.radius {
                        chrome.boxes.append(.init(frame: outline, color: color.withAlphaComponent(0.2), radius: radius, bar: nil))
                    }
                    chrome.parts.append(.init(suffix: "lb", text: .init(badge, drawingSize: badge.layoutSize, origin: frame.origin),
                                              region: row.chatInteraction.peer is TelegramChannel ? .adminBadge : nil))
                }
            }
            if let forward = measured.forward, let message = row.message {
                forward.append(message: message, authorHeight: header?.frame.height, bubble: .zero, rowHeight: row.height,
                               incoming: incoming, suffix: "lf", to: &chrome)
            }
            if showsAvatar {
                let frame = ChatRowGeometry.avatarFrame(leftInset: row.leftInset, rowHeight: row.height, isBubbled: false)
                ChatCompactChrome.addAvatar(peer, message: row.message, frame: frame,
                                            hosted: ChatCompactChrome.hostsListAvatar(peer, hasStories: storyAvatar), row: row, to: &chrome)
            }
            marks.append(to: &chrome, row: row, at: stamp)
            ChatCompactChrome.shareButton(bubble: .zero, stamp: stamp, presentation: row.presentation, scale: row.presentation.scaleFactor,
                                          listWidth: row.width, shares: row.isSharable).map { chrome.addShare($0) }
            if let media = row as? ChatCompactMediaChromeRow, let comments = media.comments {
                _ = chrome.addComments(comments.drawn(bubbleMode: false), content: media.chromeContent, rowHeight: row.height)
            }
            return chrome
        }
    }
}
