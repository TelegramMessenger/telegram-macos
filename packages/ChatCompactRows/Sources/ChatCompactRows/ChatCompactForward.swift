import Cocoa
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
import LoomAppKit; import FoundationUtils
import InputView
import LoomUI
import InputDataUI

public enum ChatCompactForward {
    public static let contentInset: CGFloat = 10

    public final class Source {
        public let text: ChatTextSpans
        public let photo: (peer: Peer, range: NSRange)?
        public let line: ChatRowGeometry.ForwardLineKind?
        public let heading: ChatHostSelectableText?
        public let lineColor: NSColor?
        public let isList: Bool
        public let hasLink: Bool
        public let psa: Bool

        public init(text: ChatTextSpans, photo: (peer: Peer, range: NSRange)? = nil, line: ChatRowGeometry.ForwardLineKind? = nil,
             heading: ChatHostSelectableText? = nil, lineColor: NSColor? = nil, isList: Bool = false, hasLink: Bool = false, psa: Bool = false) {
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
            let row = ChatCompactRowGeometry.self
            let top = source.isList ? row.listTopOffset + 1 : row.topOffset
            return ChatRowGeometry.forwardNamePoint(.init(
                inset: CGPoint(x: row.listLeftInset + leadingInset + contentInset, y: top + (authorHeight ?? 0) + headingHeight),
                bubbleFrame: bubble, contentFrame: .zero, isBubbled: !source.isList, hasBubble: !source.isList,
                isIncoming: incoming, bubbleInset: row.bubbleInset, additionInset: row.additionInset,
                accessoryWidth: nil, hasAuthor: authorHeight != nil))
        }

        @discardableResult
        public func appendPhoto(message: Message?, textOrigin: CGPoint, to chrome: inout ChatLoomDrawnRowChrome) -> CGRect? {
            guard let photo = source.photo, let photoOffset else { return nil }
            let frame = CGRect(origin: textOrigin.offsetBy(dx: photoOffset.x, dy: photoOffset.y).toScreenPixel, size: CGSize(width: 14, height: 14))
            chrome.avatars.append((peer: photo.peer, message: message, name: ChatLoomDrawnChromeAvatars.name(photo.peer, message: message),
                                        frame: frame))
            chrome.regions.append((.forwardPhoto, frame))
            chrome.families.insert(.avatars)
            return frame
        }

        public func append(message: Message?, authorHeight: CGFloat?, bubble: CGRect, incoming: Bool, families: inout ChatLoomBubbleFamilies,
                    extras: inout ChatLoomTextBubble.Extras, chrome: inout ChatLoomDrawnRowChrome) -> Bool {
            let point = origin(authorHeight: authorHeight, bubble: bubble, incoming: incoming)
            let frame = CGRect(origin: point, size: text.layoutSize)
            guard ChatLoomTextBubble.valid(frame), let used = ChatLoomTextBubble.textFamilies(text) else { return false }
            families.formUnion(used)
            families.formUnion(source.psa ? .headers : [.headers, .links])
            extras.parts.append(.init(suffix: "f", text: .init(text, drawingSize: frame.size, origin: point)))
            extras.regions.append((.forwardName, frame))
            if let frame = appendPhoto(message: message, textOrigin: point, to: &chrome) {
                extras.regions.append((.forwardPhoto, frame))
                families.insert(.avatars)
            }
            return true
        }

        public func append(message: Message?, authorHeight: CGFloat?, bubble: CGRect, rowHeight: CGFloat, incoming: Bool, suffix: String,
                    to chrome: inout ChatLoomDrawnRowChrome) {
            let point = origin(authorHeight: authorHeight, bubble: bubble, incoming: incoming)
            let frame = CGRect(origin: point, size: text.layoutSize)
            chrome.parts.append(.init(suffix: suffix, text: .init(text, drawingSize: frame.size, origin: point)))
            chrome.regions.append((.forwardName, frame))
            chrome.families.formUnion([.headers, .links])
            appendPhoto(message: message, textOrigin: point, to: &chrome)
            guard source.isList else { return }
            let row = ChatCompactRowGeometry.self
            let top = row.listTopOffset + 1 + (authorHeight ?? 0)
            if let heading = source.heading {
                let frame = ChatRowGeometry.forwardHeaderFrame(leftInset: row.listLeftInset + leadingInset, top: top, size: heading.layoutSize)
                chrome.parts.append(.init(suffix: "lh", text: .init(heading, drawingSize: frame.size, origin: frame.origin)))
            }
            if let kind = source.line, let color = source.lineColor {
                let frame = ChatRowGeometry.forwardLineFrame(kind: kind, rowHeight: ceil(rowHeight), leftInset: row.listLeftInset + leadingInset,
                                                             nameTop: top + headingHeight, topOffset: row.listTopOffset, isBubbled: false)
                let r = frame.width / 2
                let corners: (CGFloat, CGFloat, CGFloat, CGFloat)
                switch kind {
                case .full: corners = (r, r, 0, r)
                case .short: corners = (r, r, 0, 0)
                case .inside: corners = (0, 0, 0, 0)
                case .bottom: corners = (0, 0, r, r)
                }
                chrome.lines.append((frame: frame, color: color, corners: corners))
            }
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

    public static func showPsa(_ type: String, for view: NSView, frame: CGRect) {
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

    static func accentInk(_ presentation: TelegramPresentationTheme, incoming: Bool) -> NSColor {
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
            let kind: ChatRowGeometry.ForwardLineKind?
            if case .Full = itemType {
                kind = .full
            } else {
                switch forwardType {
                case .FullHeader?: kind = .full
                case .ShortHeader?: kind = .short
                case .Inside?: kind = .inside
                case .Bottom?: kind = .bottom
                case nil: kind = nil
                }
            }
            let text = ChatTextSpans(segments: [
                .init(title, font: forward.author == nil && forward.source?.isChannel != true ? .normal(.text) : .medium(.text), link: link),
                .init(" ", font: .normal(.text)),
                .init(DateUtils.string(forLastSeen: forward.date), color: presentation.colors.grayText, font: .normal(.short))
            ], color: linkColor, font: .normal(.text))
            let heading = kind == .full || kind == .short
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
        var styles: [(range: NSRange, color: NSColor?, font: NSFont?, link: Any?)] = []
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
            let lineRange = CTLineGetStringRange(line)
            let part = NSIntersectionRange(range, NSRange(location: lineRange.location, length: lineRange.length))
            guard part.length > 0 else { continue }
            var startSecondary: CGFloat = 0
            var endSecondary: CGFloat = 0
            let start = CTLineGetOffsetForStringIndex(line, part.location, &startSecondary)
            let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(part), &endSecondary)
            let left = start == end ? min(start, startSecondary, endSecondary) : min(start, end)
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

    public static func showHiddenName(for view: NSView, frame: CGRect) {
        LoomTooltip.show(at: .init(view: view, rect: frame), text: L.chat.tooltipHiddenForwardName, pointsAtMouse: true)
    }
}

extension ChatLoomDrawnChrome {
    public mutating func addForward(_ header: ChatCompactForward.Header, message: Message?, account: Account?, author: ChatCompactChrome.Header?,
                             bubble: CGRect, incoming: Bool, suffix: String) {
        let origin = header.origin(authorHeight: author?.height, bubble: bubble, incoming: incoming)
        let frame = CGRect(origin: origin, size: header.text.layoutSize)
        extras.parts.append(.init(suffix: suffix, text: .init(header.text, drawingSize: frame.size, origin: origin)))
        extras.regions.append((.forwardName, frame))
        heads.append(.init(frame: frame, layout: header.text, role: .forward, selectable: false))
        families.insert(.headers)
        var row = rowChrome ?? ChatLoomDrawnRowChrome()
        if row.account == nil { row.account = account }
        if rowChrome == nil { row.stamp = stamp }
        guard let photo = header.appendPhoto(message: message, textOrigin: origin, to: &row) else { return }
        rowChrome = row
        extras.regions.append((.forwardPhoto, photo))
        families.insert(.avatars)
    }
}
