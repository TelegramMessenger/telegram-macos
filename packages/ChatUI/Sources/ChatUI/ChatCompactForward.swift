import Cocoa
import ChatHistoryModel
import DateUtils
import Localization
import MessageUtils
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum ChatCompactForward {
    static let contentInset: CGFloat = 10

    final class Source {
        let string: NSAttributedString
        let photo: (peer: Peer, range: NSRange)?
        let line: ChatRowGeometry.ForwardLineKind?
        let heading: ChatHostSelectableText?
        let lineColor: NSColor?
        let isList: Bool
        let hasLink: Bool
        let psa: Bool

        init(string: NSAttributedString, photo: (peer: Peer, range: NSRange)? = nil, line: ChatRowGeometry.ForwardLineKind? = nil,
             heading: ChatHostSelectableText? = nil, lineColor: NSColor? = nil, isList: Bool = false, hasLink: Bool = false, psa: Bool = false) {
            self.psa = psa
            self.string = string
            self.photo = photo
            self.line = line
            self.heading = heading
            self.lineColor = lineColor
            self.isList = isList
            self.hasLink = hasLink
        }
    }

    final class Header {
        let text: ChatHostSelectableText
        let source: Source
        let photoOffset: CGPoint?

        init(text: ChatHostSelectableText, source: Source, photoOffset: CGPoint?) {
            self.text = text
            self.source = source
            self.photoOffset = photoOffset
        }

        var height: CGFloat { text.layoutSize.height + headingHeight }
        private var headingHeight: CGFloat {
            source.heading.map { $0.layoutSize.height + ChatHistoryMetrics.defaultContentInnerInset } ?? 0
        }

        func origin(authorHeight: CGFloat?, bubble: CGRect, incoming: Bool) -> CGPoint {
            let row = ChatCompactRowGeometry.self
            let top = source.isList ? row.listTopOffset + 1 : row.topOffset
            return ChatRowGeometry.forwardNamePoint(.init(
                inset: CGPoint(x: row.listLeftInset + contentInset, y: top + (authorHeight ?? 0) + headingHeight),
                bubbleFrame: bubble, contentFrame: .zero, isBubbled: !source.isList, hasBubble: !source.isList,
                isIncoming: incoming, bubbleInset: row.bubbleInset, additionInset: row.additionInset,
                accessoryWidth: nil, hasAuthor: authorHeight != nil))
        }

        @discardableResult
        func appendPhoto(message: Message?, textOrigin: CGPoint, to chrome: inout ChatLoomDrawnRowChrome) -> CGRect? {
            guard let photo = source.photo, let photoOffset else { return nil }
            let frame = CGRect(origin: textOrigin.offsetBy(dx: photoOffset.x, dy: photoOffset.y).toScreenPixel, size: CGSize(width: 14, height: 14))
            chrome.avatars.append(.init(peer: photo.peer, message: message, name: ChatLoomDrawnChromeAvatars.name(photo.peer, message: message),
                                        frame: frame, border: 0, borderColor: nil))
            chrome.regions.append((.forwardPhoto, frame))
            chrome.families.insert(.avatars)
            return frame
        }

        func append(message: Message?, authorHeight: CGFloat?, bubble: CGRect, incoming: Bool, families: inout ChatLoomBubbleFamilies,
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

        func append(message: Message?, authorHeight: CGFloat?, bubble: CGRect, rowHeight: CGFloat, incoming: Bool, suffix: String,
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
                let frame = ChatRowGeometry.forwardHeaderFrame(leftInset: row.listLeftInset, top: top, size: heading.layoutSize)
                chrome.parts.append(.init(suffix: "lh", text: .init(heading, drawingSize: frame.size, origin: frame.origin)))
            }
            if let kind = source.line, let color = source.lineColor {
                let frame = ChatRowGeometry.forwardLineFrame(kind: kind, rowHeight: ceil(rowHeight), leftInset: row.listLeftInset,
                                                             nameTop: top + headingHeight, topOffset: row.listTopOffset, isBubbled: false)
                let r = frame.width / 2
                let corners: (CGFloat, CGFloat, CGFloat, CGFloat)
                switch kind {
                case .full: corners = (r, r, 0, r)
                case .short: corners = (r, r, 0, 0)
                case .inside: corners = (0, 0, 0, 0)
                case .bottom: corners = (0, 0, r, r)
                }
                chrome.lines.append(.init(frame: frame, color: color, corners: corners))
            }
        }
    }

    static func hasTrailingInset(_ entry: ChatHistoryEntry) -> Bool {
        if case .MessageEntry(_, _, _, _, _, _?, _) = entry { return true }
        return false
    }

    static func showsMusicForward(_ message: Message) -> Bool {
        guard let info = message.forwardInfo, let source = info.source, source.isChannel else { return false }
        return info.author?.id == source.id
    }

    static let psaInset: CGFloat = 30

    static func psaText(_ type: String) -> NSAttributedString {
        parseMarkdownIntoAttributedString(localizedPsa("psa.text", type: type), attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: .white), bold: MarkdownAttributeSet(font: .bold(.text), textColor: .white), link: MarkdownAttributeSet(font: .normal(.text), textColor: .link), linkAttribute: { contents in
            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink(contents, { url in
                LinkHooks.shared.openExternalLink(url, false)
            }))
        }))
    }

    static func showPsa(_ type: String, for view: NSView, frame: CGRect) {
        tooltip(for: view, text: "", attributedText: psaText(type), interactions: LinkHooks.shared.globalLinkExecutor(), rect: frame)
    }

    static func supports(_ message: Message, psa: Bool = false) -> Bool {
        guard let forward = message.forwardInfo else { return true }
        let hasTitle = !forward.authorTitle.isEmpty || (forward.source?.isChannel == true && !forward.source!.displayTitle.isEmpty)
        return !message.isImported && (psa || forward.psaType == nil) && hasTitle
    }

    static func supportsHiddenName(_ message: Message) -> Bool {
        guard let forward = message.forwardInfo else { return true }
        if let channel = message.peers[message.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
            return false
        }
        return isHidden(forward) && forward.sourceMessageId == nil && supports(message)
    }

    static func isHidden(_ forward: MessageForwardInfo) -> Bool {
        forward.author == nil && forward.source == nil
    }

    static func source(_ message: Message, presentation: TelegramPresentationTheme, incoming: Bool, hasBubble: Bool = true) -> Source? {
        guard let name = message.forwardInfo?.authorSignature, supportsHiddenName(message) else { return nil }
        let color = !hasBubble ? presentation.colors.grayText : incoming ? presentation.chat.linkColor(true, true) : presentation.chat.grayText(false, true)
        return .init(string: .initialize(string: L.chat.bubblesForwardedFromNew(name), color: color, font: .normal(.short)))
    }

    static func source(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction,
                       presentation: TelegramPresentationTheme, incoming: Bool, hasBubble: Bool = true) -> Source? {
        if let story = story(message, entry: entry, interaction: interaction, presentation: presentation, incoming: incoming) {
            return story
        }
        guard let forward = message.forwardInfo, supports(message, psa: true),
              case let .MessageEntry(_, _, _, renderType, itemType, forwardType, _) = entry else { return nil }
        let isList = renderType == .list
        if forward.psaType != nil, isList { return nil }
        if !isList, let hidden = source(message, presentation: presentation, incoming: incoming, hasBubble: hasBubble) { return hidden }
        let linkColor = forward.psaType != nil ? presentation.chat.greenUI(incoming, true) : presentation.chat.linkColor(incoming, !isList)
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
            let text = NSMutableAttributedString()
            let range = text.append(string: title, color: linkColor, font: forward.author == nil && forward.source?.isChannel != true ? .normal(.text) : .medium(.text))
            if let link { text.addAttribute(.link, value: link, range: range) }
            _ = text.append(string: " ")
            _ = text.append(string: DateUtils.string(forLastSeen: forward.date), color: presentation.colors.grayText, font: .normal(.short))
            let heading = kind == .full || kind == .short
                ? ChatCompactChrome.line(.initialize(string: L.messages.forwardHeader, color: presentation.colors.grayText, font: .normal(.text)), interactions: TextViewInteractions())
                : nil
            return .init(string: text, line: kind, heading: heading, lineColor: linkColor, isList: true, hasLink: link != nil)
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
        let text = NSMutableAttributedString(attributedString: .initialize(string: string, color: forward.psaType != nil ? linkColor : !hasBubble ? presentation.colors.grayText : incoming ? linkColor : presentation.chat.grayText(false, true), font: .normal(.short)))
        var photo: (peer: Peer, range: NSRange)?
        let range = string.nsstring.range(of: forward.psaType != nil ? title : name)
        if range.location != NSNotFound {
            if let link {
                text.addAttribute(.link, value: link, range: range)
            }
            if let author = avatarPeer {
                text.addAttribute(.font, value: NSFont.medium(.short), range: range)
                let placeholder = string.nsstring.range(of: ":##")
                if placeholder.location != NSNotFound, NSMaxRange(placeholder) < range.location {
                    let range = NSRange(location: placeholder.location + 1, length: placeholder.length - 1)
                    text.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
                    photo = (author, range)
                }
            }
        }
        return Source(string: text, photo: photo, hasLink: link != nil && range.location != NSNotFound, psa: forward.psaType != nil)
    }

    static func story(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction,
                      presentation: TelegramPresentationTheme, incoming: Bool) -> Source? {
        guard let story = message.media.first as? TelegramMediaStory, !story.isMention, !message.isExpiredStory,
              let author = message.peers[story.storyId.peerId] else { return nil }
        let isList = entry.renderType == .list
        let color = isList ? presentation.colors.grayText : incoming ? presentation.chat.linkColor(true, true) : presentation.chat.grayText(false, true)
        let name = author.compactDisplayTitle
        let string = L.chat.bubblesForwardedStory(name).replacingOccurrences(of: "[\(name)]()", with: name)
        let text = NSMutableAttributedString(attributedString: .initialize(string: string, color: color, font: .normal(.short)))
        let range = string.nsstring.range(of: name, options: .backwards)
        if range.location != NSNotFound {
            text.addAttribute(.font, value: NSFont.medium(.short), range: range)
            text.addAttribute(.link, value: ChatHistoryLink.peerInfo(link: "", peerId: author.id, action: nil, openChat: false, postId: nil, callback: interaction.openInfo), range: range)
        }
        return Source(string: text, isList: isList, hasLink: range.location != NSNotFound)
    }

    static func measure(_ source: Source?, blockWidth: CGFloat) -> Header? {
        guard let source else { return nil }
        let width = max(1, min(blockWidth, 250))
        if !source.hasLink, !source.isList, let host = ChatCompactTextLayout.body(source.string, maxWidth: width), host.lines.count <= 2 {
            return .init(text: .init(host: host, string: source.string, interactions: TextViewInteractions(), mayItems: false), source: source, photoOffset: nil)
        }
        let layout = TextViewLayout(source.string, maximumNumberOfLines: source.isList ? 1 : 2, truncationType: .end, alwaysStaticItems: true)
        layout.measure(width: width)
        guard let host = ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 0, families: source.hasLink ? .links : [], links: []) else { return nil }
        let interactions = source.hasLink ? LinkHooks.shared.globalLinkExecutor() : TextViewInteractions()
        let offset = source.photo.map { photo in
            layout.rects(photo.range).last.map { CGPoint(x: $0.0.minX + 2, y: $0.0.minY) } ?? .zero
        }
        return .init(text: .init(host: host, string: source.string, interactions: interactions, mayItems: false), source: source, photoOffset: offset)
    }

    static func accessibility(_ message: Message, accountPeerId: PeerId? = nil) -> ChatMessageAccessibility.Forward? {
        guard let forward = message.forwardInfo else { return nil }
        if let author = forward.author {
            return author.id == accountPeerId ? .you : .from(author.displayTitle)
        }
        return forward.authorSignature.map { .from($0) }
    }

    static func canShare(_ message: Message, incoming: Bool, interaction: ChatInteraction) -> Bool {
        guard !message.isScheduledMessage, incoming, let forward = message.forwardInfo,
              !message.isCopyProtected(cachedData: interaction.presentation.cachedData) else { return false }
        for peer in [message.chatPeer(interaction.interactionContext.peerId), message.author, forward.author, forward.source] {
            if let channel = peer as? TelegramChannel { return channel.isChannel }
            if let user = peer as? TelegramUser, user.botInfo != nil { return false }
        }
        return false
    }

    static func dateSuffix(_ message: Message) -> String {
        guard let forward = message.forwardInfo, message.editedAttribute == nil, message.id.namespace != Namespaces.Message.Cloud else { return "" }
        return " (\(DateSelectorUtil.chatFullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(forward.date)))))"
    }

    static func showHiddenName(for view: NSView, frame: CGRect) {
        tooltip(for: view, text: L.chat.tooltipHiddenForwardName, autoCorner: false, rect: frame)
    }
}

extension ChatLoomDrawnChrome {
    mutating func addForward(_ header: ChatCompactForward.Header, message: Message?, account: Account?, author: ChatCompactChrome.Header?,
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
