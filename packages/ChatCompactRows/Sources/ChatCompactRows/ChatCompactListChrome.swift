import Cocoa
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import LoomCore
import LoomUI
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils
import InputView

public protocol ChatCompactListRow: ChatFloatingAvatarRow {
    var listChrome: ChatCompactChrome.List? { get }
}

extension ChatCompactListRow {
    public var listStampShift: CGFloat {
        !isBubbled && chatInteraction.presentation.selectionState != nil
            ? ChatCompactRowGeometry.rightInset - ChatCompactChrome.List.selectionInset : 0
    }
}

extension ChatCompactChrome {
    public struct List {
        public static let selectionInset: CGFloat = 44
        public let chat: Chat
        public let peer: Peer
        public let date: ChatHostSelectableText
        public let state: CGImage?
        public let read: CGImage?
        public let look: ChatHistoryStatus.Look
        public let right: ChatCompactRowGeometry.RightFrames
        public let channel: Channel?
        public let showsAvatar: Bool
        public let avatarColumn: Bool
        public let author: ChatTextSpans?
        public let badge: ChatHostSelectableText?
        public let badgeBox: NSColor?
        public let status: ChatCompactChrome.Header.Status?
        public let storyAvatar: Bool
        public let incoming: Bool
        public var forward: ChatCompactForward.Source?
        public var forwardTrailing = false
        public var forwardShare = false
        public var leadingInset: CGFloat = 0
        public var reply: ChatCompactReply?
        public let edit: Edit?
        public let paid: Paid?
        private let measured = Measured()

        public final class Measured {
            public var forward: ChatCompactForward.Header?
            public var blockWidth: CGFloat = 0
        }

        public var forwardHeader: ChatCompactForward.Header? { measured.forward }
        public var share: Bool { channel?.share == true || forwardShare }
        public var forwardInset: CGFloat { forward == nil ? 0 : ChatCompactForward.contentInset }
        public var forwardTrailingInset: CGFloat { forward != nil && forwardTrailing ? ChatCompactForward.contentInset : 0 }

        public mutating func attach(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, showsForward: Bool = true) -> Bool {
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
            if ChatHistoryReply.hasReference(message) {
                reply = ChatCompactReply(message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: false, hasBubble: false)
            }
            return true
        }

        public struct Header {
            public let author: ChatHostSelectableText
            public let frame: CGRect

            public init(author: ChatHostSelectableText, frame: CGRect) {
                self.author = author
                self.frame = frame
            }
        }

        public var rightSize: CGSize { right.size }

        public init?(_ message: Message, itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
              incoming: Bool, read: Bool, storyAvatar: Bool = false, delivery: (sending: Bool, failed: Bool) = (false, false),
              group: [Message] = []) {
            let context = interaction.interactionContext
            guard let chat = ChatCompactChrome.chat(message, interaction: interaction),
                  let peer = message.chatPeer(context.peerId) else { return nil }

            self.chat = chat
            self.peer = peer
            self.storyAvatar = storyAvatar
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
            guard let edit = ChatCompactChrome.edit(message, interaction: interaction, look: look, lead: channel?.rightLead ?? 0, group: group) else { return nil }
            self.edit = edit
            guard let paid = ChatCompactChrome.paid(message, presentation: presentation, isIncoming: incoming, lead: edit?.lead ?? channel?.rightLead ?? 0,
                                                    count: max(1, group.count), isList: true) else { return nil }
            self.paid = paid
            let layout: Value = [
                "date": ChatHistoryStatus.size(date.layoutSize), "state": ChatHistoryStatus.size(state?.backingSize),
                "read": ChatHistoryStatus.size(read?.backingSize), "sending": .bool(delivery.sending),
                "failed": ChatHistoryStatus.size(delivery.failed ? look.icon("failedIcon")?.backingSize : nil),
                "hidesDate": .bool(ChatCompactChrome.hidesTimestamp(message, mode: interaction.mode, isIncoming: incoming, isList: true)),
                "hasEdit": .bool(edit?.label != nil), "editLead": edit.map { .double($0.lead) } ?? .null,
                "paidLead": paid.map { .double($0.lead) } ?? .null, "channelLead": channel.map { .double($0.rightLead) } ?? .null,
                "height": .double(ChatCompactRowGeometry.rightHeight), "rtl": .bool(LoomView.interfaceRightToLeft),
                "m": ChatHistoryMetrics.current.status
            ]
            guard let right = ChatHistoryStatus.plan("place", layout).flatMap(ChatHistoryStatus.frames) else { return nil }
            self.right = right

            switch itemType {
            case let .Full(rank, rankType, header):
                showsAvatar = !interaction.assistantLayout
                let titlePeer = chat == .channel ? message.peers[message.id.peerId] ?? peer : peer
                let namesAuthor = !interaction.assistantLayout || interaction.mode.customChatContents?.showsAuthor(message) == true
                if header == .normal, namesAuthor, !titlePeer.displayTitle.isEmpty {
                    let color = ChatCompactChrome.authorColor(titlePeer, interaction: interaction, presentation: presentation, incoming: incoming, bubbled: false)
                    let name = ChatTextSpans.Segment(titlePeer.displayTitle, link: ChatHistoryLink.peerInfo(link: "", peerId: titlePeer.id, action: nil,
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

        public func blockWidth(_ width: CGFloat) -> CGFloat {
            ChatCompactRowGeometry.listBlockWidth(rowWidth: width, rightWidth: showsAvatar && right.date != nil ? date.layoutSize.width : right.width, leadingInset: leadingInset, avatarColumn: avatarColumn) - forwardInset - forwardTrailingInset
        }

        public func header(width: CGFloat) -> Header? {
            measured.blockWidth = width
            measured.forward = ChatCompactForward.measure(forward, blockWidth: width, leadingInset: leadingInset)
            guard let author else { return nil }
            let limit = max(1, width - right.width - (badge?.layoutSize.width ?? 0) - (status?.size.width ?? 0))
            guard let label = ChatHostSelectableText(author, width: limit, lines: 1, mode: .textView, interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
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

        public func contentFrame(size: CGSize, header: Header?, media: Bool = false) -> CGRect {
            ChatHistoryStatus.rect(contentPlan(size: size, header: header, media: media)["frame"]) ?? .zero
        }

        public func stamp(width: CGFloat) -> CGRect {
            ChatHistoryStatus.rect(ChatHistoryStatus.plan("listStamp", .record(listFacts(width: width)))?["frame"]) ?? .zero
        }

        public func height(content: CGRect, extra: CGFloat = 0) -> CGFloat {
            var facts = listFacts(width: 0)
            facts["bottom"] = .double(content.maxY)
            facts["extra"] = .double(extra)
            return ChatHistoryStatus.plan("listHeight", .record(facts))?["height"]?.asFiniteDouble ?? 0
        }

        public func drawing(row: any ChatCompactListRow, header: Header?, stamp: CGRect) -> ChatLoomDrawnRowChrome {
            var chrome = ChatLoomDrawnRowChrome(families: [.listMode], account: row.context.account, stamp: stamp)
            ChatCompactChrome.Delivery.make(right, stamp: stamp, look: look)?.append(to: &chrome)
            if let header, let ink = ChatCompactChrome.listHeaderInk(author: header.frame, status: status?.size,
                                                                      badge: badge?.layoutSize, badgeBackground: badgeBox != nil) {
                chrome.parts.append(.init(suffix: "ln", text: .init(header.author, drawingSize: ink.name.size, origin: ink.name.origin)))
                chrome.regions.append((.senderName, ink.name))
                chrome.families.insert(.links)
                if let status, let frame = ink.status {
                    _ = ChatCompactRowHelpers.addStatus(status, frame: frame, message: row.message, to: &chrome)
                }
                if let badge, let frame = ink.badge {
                    if let color = badgeBox, let outline = ink.outline, let radius = ink.radius {
                        chrome.boxes.append(.init(frame: outline, color: color.withAlphaComponent(0.2), radius: radius, bar: nil))
                    }
                    chrome.parts.append(.init(suffix: "lb", text: .init(badge, drawingSize: badge.layoutSize, origin: frame.origin)))
                    if row.chatInteraction.peer is TelegramChannel {
                        chrome.regions.append((.adminBadge, frame))
                    }
                }
            }
            if let forward = measured.forward, let message = row.message {
                forward.append(message: message, authorHeight: header?.frame.height, bubble: .zero, rowHeight: row.height,
                               incoming: incoming, suffix: "lf", to: &chrome)
            }
            if showsAvatar {
                let frame = ChatRowGeometry.avatarFrame(leftInset: row.leftInset, rowHeight: row.height, isBubbled: false)
                ChatCompactChrome.addAvatar(peer, message: row.message, frame: frame,
                                            hosted: ChatCompactChrome.hostsListAvatar(peer, hasStories: storyAvatar), to: &chrome)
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
            channel?.appendListStamp(at: stamp, to: &chrome)
            if row.isSharable, let share = ChatCompactChrome.shareButton(bubble: .zero, stamp: stamp, presentation: row.presentation,
                                                                          scale: row.presentation.scaleFactor, listWidth: row.width) {
                chrome.share = share
                chrome.regions.append((.share, share.frame))
                chrome.families.insert(.share)
            }
            if let media = row as? ChatCompactMediaChromeRow, let comments = media.comments {
                let height = Comments.height
                let content = media.chromeContent
                let frame = CGRect(x: content.minX, y: row.height - 2 - height, width: max(content.width, comments.width + 10), height: height)
                _ = chrome.addComments(comments.drawn(bubbleMode: false), frame: frame)
            }
            return chrome
        }
    }
}
