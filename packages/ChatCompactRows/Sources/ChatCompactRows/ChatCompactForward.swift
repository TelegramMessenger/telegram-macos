import Foundation
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import ObjcUtils
import Localization
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices; import FoundationUtils
import InputView
import LoomCore; import LoomUI
import InputDataUI

public enum ChatCompactForward {
    public static let contentInset: CGFloat = 10

    public final class Source {
        public let text: ChatTextSpans
        public let photo: (peer: Peer, range: NSRange)?
        public let line: String?
        public let heading: ChatHostSelectableText?
        public let lineColor: PlatformColor?
        public let isList: Bool
        public let hasLink: Bool
        public let psa: Bool

        public init(text: ChatTextSpans, photo: (peer: Peer, range: NSRange)? = nil, line: String? = nil,
             heading: ChatHostSelectableText? = nil, lineColor: PlatformColor? = nil, isList: Bool = false, hasLink: Bool = false, psa: Bool = false) {
            self.psa = psa
            self.text = text
            self.photo = photo
            self.line = line
            self.heading = heading
            self.lineColor = lineColor
            self.isList = isList
            self.hasLink = hasLink
        }
    }

    public final class Header {
        public let text: ChatHostSelectableText
        public let source: Source
        public let photoOffset: CGPoint?
        public let leadingInset: CGFloat

        public init(text: ChatHostSelectableText, source: Source, photoOffset: CGPoint?, leadingInset: CGFloat = 0) {
            self.text = text
            self.source = source
            self.photoOffset = photoOffset
            self.leadingInset = leadingInset
        }

        public var height: CGFloat { text.layoutSize.height + headingHeight }
        private var headingHeight: CGFloat {
            source.heading.map { $0.layoutSize.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0
        }

        public func origin(authorHeight: CGFloat?, bubble: CGRect, incoming: Bool) -> CGPoint {
            place(authorHeight: authorHeight, bubble: bubble, incoming: incoming).name.origin
        }

        fileprivate func place(authorHeight: CGFloat?, bubble: CGRect, incoming: Bool, rowHeight: CGFloat = 0) -> (name: CGRect, photo: CGRect?, plan: LoomRecord) {
            let size = ChatHistoryStatus.size
            let plan = ChatHistoryStatus.plan("forwardHeader", [
                "m": ChatHistoryMetrics.current.mediaLayout, "list": .bool(source.isList), "lead": .double(leadingInset), "bubble": .double(bubble.minX),
                "incoming": .bool(incoming), "author": authorHeight.map { .double($0) } ?? .null, "name": size(text.layoutSize), "heading": size(source.heading?.layoutSize),
                "photo": photoPoint,
                "line": source.line.map { .string($0) } ?? .null, "height": .double(rowHeight)
            ]) ?? LoomRecord()
            return (ChatHistoryStatus.rect(plan["name"]) ?? .zero, ChatHistoryStatus.rect(plan["photo"])?.toScreenPixel, plan)
        }

        public func side(of content: CGRect, leading: Bool, y: CGFloat, reply: CGFloat? = nil) -> (frame: CGRect, name: CGRect, photo: CGRect?) {
            let plan = ChatHistoryStatus.plan("forwardSide", [
                "x": .double(content.minX), "width": .double(content.width), "y": .double(y), "reply": reply.map { .double($0) } ?? .null,
                "leading": .bool(leading), "name": ChatHistoryStatus.size(text.layoutSize), "photo": photoPoint
            ]) ?? LoomRecord()
            return (ChatHistoryStatus.rect(plan["frame"]) ?? .zero, ChatHistoryStatus.rect(plan["name"]) ?? .zero, ChatHistoryStatus.rect(plan["photo"])?.toScreenPixel)
        }

        private var photoPoint: Value {
            source.photo == nil ? .null : ChatHistoryStatus.size(photoOffset.map { CGSize(width: $0.x, height: $0.y) })
        }

        public func appendPhoto(_ frame: CGRect?, message: Message?, to chrome: inout ChatLoomDrawnRowChrome) {
            guard let photo = source.photo, let frame else { return }
            chrome.avatars.append((peer: photo.peer, message: message, name: ChatLoomDrawnChromeAvatars.name(photo.peer, message: message),
                                        frame: frame))
            chrome.regions.append((.forwardPhoto, frame))
            chrome.families.insert(.avatars)
        }

        public func append(message: Message?, authorHeight: CGFloat?, bubble: CGRect, incoming: Bool, families: inout ChatLoomBubbleFamilies,
                    extras: inout ChatLoomTextBubble.Extras, chrome: inout ChatLoomDrawnRowChrome) -> Bool {
            let (frame, photo, _) = place(authorHeight: authorHeight, bubble: bubble, incoming: incoming)
            guard ChatLoomTextBubble.valid(frame), let used = ChatLoomTextBubble.textFamilies(text) else { return false }
            families.formUnion(used)
            families.formUnion(source.psa ? .headers : [.headers, .links])
            extras.parts.append(.init(suffix: "f", text: .init(text, drawingSize: frame.size, origin: frame.origin)))
            extras.regions.append((.forwardName, frame))
            appendPhoto(photo, message: message, to: &chrome)
            if let photo {
                extras.regions.append((.forwardPhoto, photo))
                families.insert(.avatars)
            }
            return true
        }

        public func append(message: Message?, authorHeight: CGFloat?, bubble: CGRect, rowHeight: CGFloat, incoming: Bool, suffix: String,
                    to chrome: inout ChatLoomDrawnRowChrome) {
            let (frame, photo, plan) = place(authorHeight: authorHeight, bubble: bubble, incoming: incoming, rowHeight: rowHeight)
            chrome.parts.append(.init(suffix: suffix, text: .init(text, drawingSize: frame.size, origin: frame.origin)))
            chrome.regions.append((.forwardName, frame))
            chrome.families.formUnion([.headers, .links])
            appendPhoto(photo, message: message, to: &chrome)
            if let heading = source.heading, let frame = ChatHistoryStatus.rect(plan["heading"]) {
                chrome.parts.append(.init(suffix: "lh", text: .init(heading, drawingSize: frame.size, origin: frame.origin)))
            }
            if let color = source.lineColor, let frame = ChatHistoryStatus.rect(plan["line"]), case let .record(line)? = plan["line"],
               let corners = line["corners"]?.asList?.compactMap(\.asFiniteDouble), corners.count == 4 {
                chrome.lines.append((frame: frame, color: color, corners: (corners[0], corners[1], corners[2], corners[3])))
            }
        }

        fileprivate func append(message: Message?, account: Account?, author: ChatCompactChrome.Header?, bubble: CGRect, incoming: Bool, suffix: String,
                                to card: inout ChatLoomDrawnChrome) {
            let (frame, photo, _) = place(authorHeight: author?.height, bubble: bubble, incoming: incoming)
            card.extras.parts.append(.init(suffix: suffix, text: .init(text, drawingSize: frame.size, origin: frame.origin)))
            card.extras.regions.append((.forwardName, frame))
            card.heads.append(.init(frame: frame, layout: text, role: .forward, selectable: false))
            card.families.insert(.headers)
            guard let photo else { return }
            var row = card.rowChrome ?? ChatLoomDrawnRowChrome(stamp: card.stamp)
            if row.account == nil { row.account = account }
            appendPhoto(photo, message: message, to: &row)
            card.rowChrome = row
            card.extras.regions.append((.forwardPhoto, photo))
            card.families.insert(.avatars)
        }
    }

    public static func hasTrailingInset(_ entry: ChatHistoryEntry) -> Bool {
        if case .MessageEntry(_, _, _, _, _, _?, _) = entry { return true }
        return false
    }

    public static func showsMusicForward(_ message: Message) -> Bool {
        guard let info = message.forwardInfo, let source = info.source, source.isChannel else { return false }
        return info.author?.id == source.id
    }

    public static let psaInset: CGFloat = 30

    public static func showPsa(_ type: String, for view: LoomView, frame: CGRect) {
        LoomTooltip.show(at: .init(view: view, rect: frame), text: localizedPsa("psa.text", type: type), markdown: true, openLink: { target in
            if let url = target as? String { LinkHooks.shared.openExternalLink(url, false) }
        })
    }

    public static func supports(_ message: Message, psa: Bool = false) -> Bool {
        guard let forward = message.forwardInfo else { return true }
        let hasTitle = !forward.authorTitle.isEmpty || (forward.source?.isChannel == true && !forward.source!.displayTitle.isEmpty)
        return !message.isImported && (psa || forward.psaType == nil) && hasTitle
    }

    public static func supportsHiddenName(_ message: Message) -> Bool {
        guard let forward = message.forwardInfo else { return true }
        if let channel = message.peers[message.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
            return false
        }
        return isHidden(forward) && forward.sourceMessageId == nil && supports(message)
    }

    public static func isHidden(_ forward: MessageForwardInfo) -> Bool {
        forward.author == nil && forward.source == nil
    }

    public static func source(_ message: Message, presentation: TelegramPresentationTheme, incoming: Bool, hasBubble: Bool = true) -> Source? {
        guard let name = message.forwardInfo?.authorSignature, supportsHiddenName(message) else { return nil }
        let color = !hasBubble ? presentation.colors.grayText : incoming ? presentation.chat.bubble(true, true).link : presentation.chat.bubble(false, true).grayText
        let accent = hasBubble && accentHeader
        return .init(text: ChatTextSpans(L.chat.bubblesForwardedFromNew(name), color: accent ? accentInk(presentation, incoming: incoming) : color,
                                         font: accent ? .medium(ChatBubbleFonts.current.forward) : .normal(ChatBubbleFonts.current.forward)))
    }

    static var accentHeader: Bool { ChatHistoryMetrics.current.forwardHeaderAccent > 0 }

    static func accentInk(_ presentation: TelegramPresentationTheme, incoming: Bool) -> PlatformColor {
        incoming ? presentation.colors.chatReplyTitleBubble_incoming : presentation.colors.chatReplyTitleBubble_outgoing
    }

    public static func source(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction,
                       presentation: TelegramPresentationTheme, incoming: Bool, hasBubble: Bool = true) -> Source? {
        if let story = story(message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming) {
            return story
        }
        guard let forward = message.forwardInfo, supports(message, psa: true),
              case let .MessageEntry(_, _, _, renderType, itemType, forwardType, _) = entry else { return nil }
        let isList = renderType == .list
        if forward.psaType != nil, isList { return nil }
        if !isList, let hidden = source(message, presentation: presentation, incoming: incoming, hasBubble: hasBubble) { return hidden }
        let linkColor = forward.psaType != nil ? presentation.chat.bubble(incoming, true).greenUI : presentation.chat.bubble(incoming, !isList).link
        let title: String
        let link: Any?
        if let source = forward.source, source.isChannel {
            let authorTitle = forward.authorTitle
            title = (forward.author?.id == source.id || authorTitle.isEmpty) ? source.displayTitle : "\(source.displayTitle) (\(authorTitle))"
            let context = interaction.interactionContext
            let address = source.addressName ?? "c/\(source.id.id._internalGetInt64Value())"
            let post = forward.sourceMessageId.map { String($0.id) } ?? ""
            link = ChatHistoryLink.inApp(for: (context.meUrlPrefix + "\(address)/\(post)").nsstring,
                                         context: context, peerId: nil, openInfo: interaction.openInfo)
        } else {
            title = forward.authorTitle
            if let channel = forward.author as? TelegramChannel, channel.username == nil, channel.participationStatus != .member {
                link = nil
            } else if let author = forward.author {
                link = ChatHistoryLink.peerInfo(link: "", peerId: author.id, action: nil, openChat: author.isChannel,
                                                postId: forward.sourceMessageId?.id, callback: interaction.openInfo)
            } else {
                link = nil
            }
        }
        if isList {
            let kind: String?
            if case .Full = itemType {
                kind = "full"
            } else {
                switch forwardType {
                case .FullHeader?: kind = "full"
                case .ShortHeader?: kind = "short"
                case .Inside?: kind = "inside"
                case .Bottom?: kind = "bottom"
                case nil: kind = nil
                }
            }
            let text = ChatTextSpans(segments: [
                .init(title, font: forward.author == nil && forward.source?.isChannel != true ? .normal(.text) : .medium(.text), link: link),
                .init(" ", font: .normal(.text)),
                .init(DateUtils.string(forLastSeen: forward.date), color: presentation.colors.grayText, font: .normal(.short))
            ], color: linkColor, font: .normal(.text))
            let heading = kind == "full" || kind == "short"
                ? ChatCompactChrome.line(ChatTextSpans(L.messages.forwardHeader, color: presentation.colors.grayText, font: .normal(.text)), interactions: TextViewInteractions())
                : nil
            return .init(text: text, line: kind, heading: heading, lineColor: linkColor, isList: true, hasLink: link != nil)
        }

        let name: String
        if let signature = forward.authorSignature, message.isAnonymousMessage {
            name = "\(title) (\(signature))"
        } else {
            name = title
        }
        let avatarPeer = forward.author ?? (forward.source?.isChannel == true ? forward.source : nil)
        let string: String
        if let psaType = forward.psaType {
            string = localizedPsa("psa.title.bubbles_new", type: psaType, args: [title])
        } else {
            string = avatarPeer == nil ? L.chat.bubblesForwardedFromNew(name) : L.chat.bubblesForwardedFromWithPhoto(name)
        }
        let accent = hasBubble && forward.psaType == nil && accentHeader
        let color = forward.psaType != nil ? linkColor : !hasBubble ? presentation.colors.grayText : accent ? accentInk(presentation, incoming: incoming) : incoming ? linkColor : presentation.chat.bubble(false, true).grayText
        var photo: (peer: Peer, range: NSRange)?
        var styles: [(range: NSRange, color: PlatformColor?, font: LoomFont?, link: Any?)] = []
        let range = string.nsstring.range(of: forward.psaType != nil ? title : name)
        if range.location != NSNotFound {
            styles.append((range, nil, avatarPeer == nil ? nil : .medium(ChatBubbleFonts.current.forward), link))
            if let author = avatarPeer {
                let placeholder = string.nsstring.range(of: ":##")
                if placeholder.location != NSNotFound, NSMaxRange(placeholder) < range.location {
                    let range = NSRange(location: placeholder.location + 1, length: placeholder.length - 1)
                    styles.append((range, .clear, nil, nil))
                    photo = (author, range)
                }
            }
        }
        let text = ChatTextSpans(string, color: color, font: accent ? .medium(ChatBubbleFonts.current.forward) : .normal(ChatBubbleFonts.current.forward), styles: styles)
        return Source(text: text, photo: photo, hasLink: link != nil && range.location != NSNotFound, psa: forward.psaType != nil)
    }

    public static func story(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction,
                      presentation: TelegramPresentationTheme, incoming: Bool) -> Source? {
        guard let story = message.media.first as? TelegramMediaStory, !story.isMention, !message.isExpiredStory,
              let author = message.peers[story.storyId.peerId] else { return nil }
        let isList = entry.renderType == .list
        let accent = !isList && accentHeader
        let color = isList ? presentation.colors.grayText : accent ? accentInk(presentation, incoming: incoming) : incoming ? presentation.chat.bubble(true, true).link : presentation.chat.bubble(false, true).grayText
        let name = author.compactDisplayTitle
        let string = L.chat.bubblesForwardedStory(name).replacingOccurrences(of: "[\(name)]()", with: name)
        let range = string.nsstring.range(of: name, options: .backwards)
        let link = ChatHistoryLink.peerInfo(link: "", peerId: author.id, action: nil, openChat: false, postId: nil, callback: interaction.openInfo)
        let text = ChatTextSpans(string, color: color, font: accent ? .medium(ChatBubbleFonts.current.forward) : .normal(ChatBubbleFonts.current.forward),
                                 styles: range.location == NSNotFound ? [] : [(range, nil, .medium(ChatBubbleFonts.current.forward), link)])
        return Source(text: text, isList: isList, hasLink: range.location != NSNotFound)
    }

    public static func measure(_ source: Source?, blockWidth: CGFloat, leadingInset: CGFloat = 0) -> Header? {
        guard let source else { return nil }
        let width = max(1, min(blockWidth, 250))
        if !source.hasLink, !source.isList, let text = ChatHostSelectableText(source.text, width: width), text.host.lines.count <= 2 {
            return .init(text: text, source: source, photoOffset: nil, leadingInset: leadingInset)
        }
        let interactions = source.hasLink ? LinkHooks.shared.globalLinkExecutor() : TextViewInteractions()
        guard let text = ChatHostSelectableText(source.text, width: width, lines: source.isList ? 1 : 2, mode: .textView, interactions: interactions) else { return nil }
        let offset = source.photo.map { photo in photoOffset(text.host, range: photo.range) ?? .zero }
        return .init(text: text, source: source, photoOffset: offset, leadingInset: leadingInset)
    }

    public static func photoOffset(_ host: LoomHostTextLayout, range: NSRange) -> CGPoint? {
        for (line, origin) in zip(host.lines, host.origins).reversed() {
            let lineRange = line.stringRange
            let part = NSIntersectionRange(range, lineRange)
            guard part.length > 0 else { continue }
            let start = line.offsets(at: part.location), end = line.offsets(at: NSMaxRange(part))
            let left = start.primary == end.primary ? min(start.primary, start.secondary, end.secondary) : min(start.primary, end.primary)
            return CGPoint(x: origin.x + left + 2, y: origin.y - host.lineHeight + 2)
        }
        return nil
    }

    public static func accessibility(_ message: Message, accountPeerId: PeerId? = nil) -> ChatMessageAccessibility.Forward? {
        guard let forward = message.forwardInfo else { return nil }
        if let author = forward.author {
            return author.id == accountPeerId ? .you : .from(author.displayTitle)
        }
        return forward.authorSignature.map { .from($0) }
    }

    public static func canShare(_ message: Message, incoming: Bool, interaction: ChatInteraction) -> Bool {
        guard !message.isScheduledMessage, incoming, let forward = message.forwardInfo,
              !message.isCopyProtected(cachedData: interaction.presentation.cachedData) else { return false }
        for peer in [message.chatPeer(interaction.interactionContext.peerId), message.author, forward.author, forward.source] {
            if let channel = peer as? TelegramChannel { return channel.isChannel }
            if let user = peer as? TelegramUser, user.botInfo != nil { return false }
        }
        return false
    }

    public static func showHiddenName(for view: LoomView, frame: CGRect) {
        LoomTooltip.show(at: .init(view: view, rect: frame), text: L.chat.tooltipHiddenForwardName, pointsAtMouse: true)
    }
}

extension ChatLoomDrawnChrome {
    public mutating func addForward(_ header: ChatCompactForward.Header, message: Message?, account: Account?, author: ChatCompactChrome.Header?,
                             bubble: CGRect, incoming: Bool, suffix: String) {
        header.append(message: message, account: account, author: author, bubble: bubble, incoming: incoming, suffix: suffix, to: &self)
    }
}
