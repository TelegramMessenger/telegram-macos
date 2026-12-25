import Foundation
import PreviewRanges
import TelegramContext
import TelegramCore
import Postbox
import LoomCore
import TelegramUtils
import TelegramTheme
import TelegramMediaResources

public struct ChatListPreviewText: Equatable {
    public enum Style: Equatable {
        case service
        case draft
        case peer
        case emoji(fileId: Int64, text: String, file: TelegramMediaFile?)
        case icon(String)
        case date(text: String, date: Int32, relative: Bool)
        case italic
        case mono
        case strike

        var isFont: Bool {
            switch self {
            case .italic, .mono: return true
            default: return false
            }
        }

        var isColor: Bool {
            switch self {
            case .peer, .draft: return true
            default: return false
            }
        }

        public var isLocalEmoji: Bool {
            guard case let .emoji(_, _, file) = self else { return false }
            return file?.resource is LocalBundleResource || file?.resource is ForumTopicIconResource
        }
    }

    public struct Mark: Equatable {
        public var location: Int
        public var length: Int
        public var style: Style

        public init(location: Int, length: Int, style: Style) {
            self.location = location
            self.length = length
            self.style = style
        }

        var end: Int { location + length }

        var spreads: Bool {
            switch style {
            case .emoji, .icon: return false
            default: return true
            }
        }
    }

    public static let clown = "🤡"
    public static let previewCharactersPerLine = String.previewCharactersPerLine
    static let previewMarksPerLine = String.previewMarksPerLine

    public private(set) var text: String
    public private(set) var marks: [Mark]

    public init(_ text: String = "", style: Style? = nil) {
        self.text = text
        let length = text.utf16.count
        self.marks = style.map { length > 0 ? [Mark(location: 0, length: length, style: $0)] : [] } ?? []
    }

    public var length: Int { text.utf16.count }

    public var coalescedMarks: [Mark] {
        var result: [Mark] = []
        for mark in marks.sorted(by: { $0.location < $1.location }) {
            if case .emoji = mark.style {
                result.append(mark)
                continue
            }
            if let index = result.lastIndex(where: { $0.style == mark.style }), result[index].end >= mark.location {
                result[index].length = max(result[index].end, mark.end) - result[index].location
            } else {
                result.append(mark)
            }
        }
        return result
    }
    public var isEmpty: Bool { text.isEmpty }

    public mutating func append(_ other: ChatListPreviewText) {
        let offset = length
        text += other.text
        marks += other.marks.map { Mark(location: $0.location + offset, length: $0.length, style: $0.style) }
    }

    public mutating func mark(_ range: NSRange, _ style: Style) {
        guard let clipped = NSRange(location: 0, length: length).intersection(range), clipped.length > 0 else { return }
        if style.isFont { cut([clipped.lowerBound..<clipped.upperBound]) { $0.isFont } }
        marks.append(Mark(location: clipped.location, length: clipped.length, style: style))
    }

    private mutating func cut(_ ranges: [Range<Int>], where matches: (Style) -> Bool) {
        marks = marks.flatMap { mark -> [Mark] in
            guard matches(mark.style), let first = ranges.first, let last = ranges.last, mark.location < last.upperBound, mark.end > first.lowerBound else { return [mark] }
            return PreviewEdits.pieces(of: mark.location..<mark.end, outside: ranges).map { Mark(location: $0.lowerBound, length: $0.count, style: mark.style) }
        }
    }

    public mutating func replace(_ range: NSRange, with replacement: String, inherits: Bool = true, adding added: Style? = nil) {
        edit([(range, replacement)], inherits: inherits, adding: added.map { style in { _, _ in style } })
    }

    public mutating func replace(_ backToFront: [(range: NSRange, text: String)], inherits: Bool = true, keeping keep: (Mark) -> Bool = { _ in true }) {
        edit(backToFront, inherits: inherits, keeping: keep)
    }

    @discardableResult
    private mutating func edit(_ backToFront: [(range: NSRange, text: String)], inherits: Bool = true, keeping keep: (Mark) -> Bool = { _ in true },
                               adding style: ((Int, String) -> Style)? = nil) -> PreviewEdits? {
        guard backToFront.contains(where: { $0.range.length > 0 }) else { return nil }
        let deletes = !inherits && backToFront.allSatisfy(\.text.isEmpty)
        var units = Array(text.utf16)
        guard let edits = PreviewEdits(backToFront: backToFront.map { (PreviewEdits.offsets(location: $0.range.location, length: $0.range.length), $0.text) },
                                       in: &units) else { return nil }
        var moved: [Mark] = []
        moved.reserveCapacity(marks.count + edits.ranges.count)
        for mark in marks {
            let range = mark.location..<mark.end
            let stretches = inherits && keep(mark)
            let parts = stretches || deletes ? edits.remap(range).map { [$0] } ?? [] : edits.remaining(range)
            if !stretches, case .emoji = mark.style, parts.map(\.count) != [mark.length] { continue }
            moved += parts.map { Mark(location: $0.lowerBound, length: $0.count, style: mark.style) }
        }
        for (range, index) in zip(edits.ranges, edits.indices).reversed() {
            guard let style, let part = edits.remap(range) else { continue }
            moved.append(Mark(location: part.lowerBound, length: part.count, style: style(index, edits.original(range))))
        }
        marks = moved
        text = NSString(characters: units, length: units.count) as String
        return edits
    }

    public mutating func singleLine() {
        if text.utf8.contains(0x0A) {
            text = text.replacingOccurrences(of: "\n", with: " ")
        }
    }

    mutating func removeBoldMarkers() {
        let source = text as NSString
        var markers: [(range: NSRange, text: String)] = []
        var cursor = 0
        while cursor < source.length {
            let marker = source.range(of: "**", options: [], range: NSRange(cursor..<source.length))
            guard marker.location != NSNotFound else { break }
            markers.append((marker, ""))
            cursor = marker.upperBound
        }
        replace(markers.reversed(), inherits: false)
    }

    mutating func insertIcon(_ name: String, for symbol: String) {
        let range = (text as NSString).range(of: symbol)
        guard range.location != NSNotFound else { return }
        replace(range, with: Self.clown, inherits: false, adding: .icon(name))
    }

    @discardableResult
    public mutating func embedEmoji(_ entities: [MessageTextEntity], associatedMedia: [MediaId: Media], ignoreSpoiler: Bool = false, offset: Int = 0) -> [MessageTextEntity] {
        let emojis = entities.compactMap { entity -> (range: Range<Int>, fileId: Int64)? in
            guard case let .CustomEmoji(_, fileId) = entity.type else { return nil }
            return (entity.range, fileId)
        }
        guard !emojis.isEmpty else { return entities }
        func positive(_ range: Range<Int>) -> Range<Int> { range.lowerBound - Int(Int32.min)..<range.upperBound - Int(Int32.min) }
        var spoilers = IndexSet()
        for entity in entities where ignoreSpoiler && entity.type == .Spoiler { spoilers.insert(integersIn: positive(entity.range)) }
        let shown = emojis.filter { !spoilers.intersects(integersIn: positive($0.range)) }.sorted { $0.range.lowerBound > $1.range.lowerBound }
        let edits = edit(shown.map { (NSRange(location: $0.range.lowerBound + offset, length: $0.range.count), Self.clown) }, adding: { index, original in
            let fileId = shown[index].fileId
            return .emoji(fileId: fileId, text: original, file: associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile)
        })
        guard let edits else { return entities }
        return entities.compactMap { entity in
            edits.remap(entity.range.lowerBound + offset..<entity.range.upperBound + offset).map { .init(range: $0.lowerBound - offset..<$0.upperBound - offset, type: entity.type) }
        }
    }

    mutating func applyStyles(_ entities: [MessageTextEntity], offset: Int) {
        for entity in entities {
            let style: Style
            switch entity.type {
            case .Strikethrough: style = .strike
            case .Italic: style = .italic
            case .Code, .Pre: style = .mono
            default: continue
            }
            mark(NSRange(location: entity.range.lowerBound + offset, length: entity.range.count), style)
        }
    }

    mutating func applyDates(_ entities: [MessageTextEntity], offset: Int) {
        let textRange = NSRange(location: 0, length: length)
        guard textRange.length > 0 else { return }
        var replacements: [(range: NSRange, style: Style)] = []
        let spoilers = entities.filter { $0.type == .Spoiler }.map(\.range)
        for entity in entities {
            guard case let .FormattedDate(format, date) = entity.type, !entity.range.isEmpty, !spoilers.contains(where: entity.range.overlaps) else { continue }
            let lower = entity.range.lowerBound + offset
            let upper = entity.range.upperBound + offset
            guard lower >= 0, upper > lower,
                  let intersection = textRange.intersection(NSRange(location: lower, length: upper - lower)), intersection.length > 0 else { continue }
            var relative = false
            if case .relative = format { relative = true }
            let formatted = formatDateTimeEntity(format: format ?? .full(timeFormat: .long, dateFormat: .long, dayOfWeek: false), date: date)
            replacements.append((intersection, .date(text: formatted, date: date, relative: relative)))
        }
        guard !replacements.isEmpty else { return }
        replacements.sort { lhs, rhs in
            lhs.range.location != rhs.range.location ? lhs.range.location > rhs.range.location : lhs.range.length > rhs.range.length
        }
        let before = marks
        var minHandledLocation = Int.max
        var kept: [Range<Int>] = []
        var relative: [(range: NSRange, text: String)] = []
        var added: [Mark] = []
        for (range, style) in replacements where range.upperBound <= minHandledLocation {
            minHandledLocation = range.location
            if case let .date(formatted, _, true) = style {
                relative.append((range, formatted))
            } else {
                kept.append(range.location..<range.upperBound)
                added += before.filter { $0.location <= range.location && range.location < $0.end && $0.spreads }
                    .map { Mark(location: range.location, length: range.length, style: $0.style) }
            }
            added.append(Mark(location: range.location, length: range.length, style: style))
        }
        cut(kept.reversed()) { $0.isFont || $0.isColor }
        marks += added
        replace(relative)
    }

    public mutating func normalizeMarkOrder() {
        let normalized = text.normalizedMarkOrder
        if normalized != text, normalized.utf16.count == length {
            text = normalized
        }
    }

    public func trimmed() -> ChatListPreviewText {
        var result = self
        for separator in ["\u{2028}", "\u{fffc}"] {
            result.text = result.text.replacingOccurrences(of: separator, with: "\n", options: .literal)
        }
        let text = result.text
        let whitespace = CharacterSet.whitespacesAndNewlines
        var rest = text[(text.unicodeScalars.firstIndex { !whitespace.contains($0) } ?? text.endIndex)...]
        while let last = rest.indices.last, let space = rest.unicodeScalars[last...].lastIndex(where: whitespace.contains) { rest = rest[..<space] }
        result.replace([NSRange(rest.endIndex..., in: text), NSRange(..<rest.startIndex, in: text)].map { ($0, "") })
        return result
    }

    private func emojiRange(at location: Int) -> NSRange? {
        for mark in marks {
            if case .emoji = mark.style, mark.location <= location, location < mark.end {
                return NSRange(location: mark.location, length: mark.length)
            }
        }
        return nil
    }

    public func previewPrefix(lines: Int) -> ChatListPreviewText {
        let count = max(1, lines)
        return previewPrefix(visibleCharacters: count * Self.previewCharactersPerLine, markBudget: count * Self.previewMarksPerLine)
    }

    func previewPrefix(visibleCharacters limit: Int, markBudget: Int) -> ChatListPreviewText {
        let length = self.length
        guard limit > 0, length > 0 else { return self }
        let (end, removals) = text.previewBounds(visibleCharacters: limit, markBudget: markBudget, embeddedRange: emojiRange(at:))
        var result = self
        result.replace((removals + [NSRange(end..<length)]).reversed().map { ($0, "") }, inherits: false)
        return result
    }
}

public func chatListPreviewText(context: any AccountContextProtocol, for message: Message?, messagesCount: Int = 1, renderedPeer: EngineRenderedPeer? = nil, draft: EngineChatList.Draft? = nil, folder: Bool = false, applyUserName: Bool = false, isPremium: Bool = false, isReplied: Bool = false, notifications: Bool = false, innerSubject: EngineMessageReplyInnerSubject? = nil) -> ChatListPreviewText {
    chatListPreviewText(accountPeerId: context.account.peerId, context: context, for: message, messagesCount: messagesCount, renderedPeer: renderedPeer, draft: draft, folder: folder, applyUserName: applyUserName, isPremium: isPremium, isReplied: isReplied, notifications: notifications, innerSubject: innerSubject)
}

public func chatListPreviewText(accountPeerId: PeerId, context: (any AccountContextProtocol)? = nil, for message: Message?, messagesCount: Int = 1, renderedPeer: EngineRenderedPeer? = nil, draft: EngineChatList.Draft? = nil, folder: Bool = false, applyUserName: Bool = false, isPremium _: Bool = false, isReplied: Bool = false, notifications: Bool = false, innerSubject: EngineMessageReplyInnerSubject? = nil) -> ChatListPreviewText {
    var preview = chatListPreviewBody(accountPeerId: accountPeerId, context: context, for: message, messagesCount: messagesCount, renderedPeer: renderedPeer, draft: draft, folder: folder, applyUserName: applyUserName, isReplied: isReplied, notifications: notifications, innerSubject: innerSubject)
    preview.normalizeMarkOrder()
    return preview
}

private func chatListPreviewBody(accountPeerId: PeerId, context: (any AccountContextProtocol)?, for message: Message?, messagesCount: Int, renderedPeer: EngineRenderedPeer?, draft: EngineChatList.Draft?, folder: Bool, applyUserName: Bool, isReplied: Bool, notifications: Bool, innerSubject: EngineMessageReplyInnerSubject?) -> ChatListPreviewText {
    if let draft, !draft.text.isEmpty {
        var result = ChatListPreviewText("\(L.chatList.draft) ", style: .draft)
        var body = ChatListPreviewText(draft.text)
        body.embedEmoji(draft.entities, associatedMedia: [:], ignoreSpoiler: true)
        result.append(body)
        result.singleLine()
        return result
    }

    if let renderedPeer, let peer = renderedPeer.peers[renderedPeer.peerId]?._asPeer() as? TelegramSecretChat {
        var text = ""
        switch peer.embeddedState {
        case .terminated:
            text = L.chatList.secretChatTerminated
        case .handshake:
            text = L.chatList.secretChatExKeys
        case .active:
            if message == nil {
                let title = renderedPeer.chatMainPeer?._asPeer().displayTitle ?? L.peer.deletedUser
                switch peer.role {
                case .creator: text = L.chatList.secretChatJoined(title)
                case .participant: text = L.chatList.secretChatCreated(title)
                }
            }
        }
        if !text.isEmpty {
            return ChatListPreviewText(text)
        }
    }

    guard let message else { return ChatListPreviewText() }

    if let reason = message.restrictedText(context?.contentSettings) {
        var result = ChatListPreviewText(reason)
        result.singleLine()
        return result
    }

    if message.text.isEmpty, message.media.isEmpty {
        if let rich = message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute {
            let preview = instantPagePreview(rich.instantPage, concealSpoilers: true)
            if !preview.text.isEmpty {
                var result = ChatListPreviewText(preview.text)
                if !notifications {
                    result.embedEmoji(preview.entities, associatedMedia: message.associatedMedia, ignoreSpoiler: true)
                }
                return result
            }
        }
        return ChatListPreviewText(L.chatList.unsupportedMessage)
    }

    let hasThumbnail = !message.containsSecretMedia && message.media.contains { media in
        if media is TelegramMediaImage { return true }
        let file: TelegramMediaFile?
        if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
            if content.image != nil { return true }
            file = content.file
        } else {
            file = media as? TelegramMediaFile
        }
        guard let file else { return false }
        return (file.isVideo && !file.isInstantVideo) || file.isGraphicFile
    }

    let (pulledText, pulledJustSpoiled) = pullTextComponents(from: message, mediaViewType: hasThumbnail ? .text : .emoji, messagesCount: messagesCount, notifications: notifications, innerSubject: innerSubject)
    let messageText: String
    let justSpoiled: String
    if !applyUserName, !pulledText.isEmpty, pulledText.utf8.contains(0x0A) {
        messageText = pulledText.replacingOccurrences(of: "\n", with: " ")
        justSpoiled = pulledJustSpoiled == pulledText ? messageText : (pulledJustSpoiled.utf8.contains(0x0A) ? pulledJustSpoiled.replacingOccurrences(of: "\n", with: " ") : pulledJustSpoiled)
    } else {
        messageText = pulledText
        justSpoiled = pulledJustSpoiled
    }

    var result = ChatListPreviewText()
    let actionMedia = messageText.isEmpty ? message.extendedMedia as? TelegramMediaAction : nil
    if !messageText.isEmpty {
        var prefix = ""
        if !isReplied, folder || applyUserName, let peer = coreMessageMainPeer(message) {
            if folder {
                let title = peer.displayTitle
                prefix = (!applyUserName && title.utf8.contains(0x0A) ? title.replacingOccurrences(of: "\n", with: " ") : title) + "\r"
            }
            if applyUserName {
                if let author = message.author as? TelegramChannel, peer.isGroup || peer.isSupergroup {
                    prefix += message.flags.contains(.Incoming) ? author.displayTitle : L.chatList.you
                    prefix += folder ? ": " : "\r"
                } else if let author = message.author as? TelegramUser, !(peer is TelegramUser), !peer.isChannel {
                    prefix += author.id == accountPeerId ? L.chatList.you : author.displayTitle
                    prefix += folder ? ": " : "\r"
                }
            }
        }
        if !prefix.isEmpty {
            result = ChatListPreviewText(prefix, style: .peer)
        }
        result.append(ChatListPreviewText(messageText))
        if prefix.isEmpty, !notifications {
            let label = chatListMediaLabelLength(messageText, caption: justSpoiled)
            if label > 0 {
                result.mark(NSRange(location: 0, length: label), .service)
            }
        }
        if !notifications, let list = listPreview(message.media.first, innerSubject: innerSubject) {
            result.embedEmoji(list.entities, associatedMedia: message.associatedMedia, offset: result.length - list.text.utf16.count)
        }
    } else if let action = actionMedia {
        let service = serviceMessageText(message, accountPeerId: accountPeerId, context: context, isReplied: isReplied)
        let gramTransferText = isReplied || folder ? nil : incomingGramTransferPreviewText(message, accountPeerId: accountPeerId, includeDiamond: notifications)
        result = ChatListPreviewText(gramTransferText ?? service.0)
        result.removeBoldMarkers()
        if !notifications, !folder, !applyUserName, result.length > 0 {
            result.mark(NSRange(location: 0, length: result.length), .service)
        }
        switch action.action {
        case let .paymentSent(currency, _, _, _, _) where currency == XTR:
            result.insertIcon(XTR_ICON, for: XTR)
        case let .paymentRefunded(_, currency, _, _, _) where currency == XTR:
            result.insertIcon(XTR_ICON, for: XTR)
        default:
            break
        }
        result.embedEmoji(service.1, associatedMedia: service.2)
    } else if let media = message.anyMedia as? TelegramMediaExpiredContent {
        switch media.data {
        case .image: result = ChatListPreviewText(L.serviceMessage.expiredPhoto)
        case .file: result = ChatListPreviewText(L.serviceMessage.expiredVideo)
        case .voiceMessage: result = ChatListPreviewText(L.serviceMessage.expiredVoiceMessage)
        case .videoMessage: result = ChatListPreviewText(L.serviceMessage.expiredVideoMessage)
        }
    }

    guard !applyUserName else { return result }

    var effective = message
    if actionMedia == nil, !message.associatedMessages.isEmpty, !(message.extendedMedia is TelegramMediaAction) {
        for case let reply as ReplyMessageAttribute in message.attributes {
            if let associated = message.associatedMessages[reply.messageId],
               let action = associated.extendedMedia as? TelegramMediaAction,
               case .pinnedMessageUpdated = action.action {
                effective = associated
            }
        }
    }
    var entities = effective.entities
    var hasCustomEmoji = false
    var hasStyle = false
    var hasFormattedDate = false
    for entity in entities {
        switch entity.type {
        case .CustomEmoji: hasCustomEmoji = true
        case .Strikethrough, .Italic, .Code, .Pre: hasStyle = true
        case .FormattedDate: hasFormattedDate = true
        default: break
        }
    }
    if hasCustomEmoji || hasStyle || hasFormattedDate {
        let range = (result.text as NSString).range(of: justSpoiled, options: [.literal, .backwards, .anchored])
        if range.location != NSNotFound {
            if hasCustomEmoji {
                entities = result.embedEmoji(entities, associatedMedia: effective.associatedMedia, ignoreSpoiler: true, offset: range.location)
            }
            if hasStyle {
                result.applyStyles(entities, offset: range.location)
            }
            if hasFormattedDate {
                result.applyDates(entities, offset: range.location)
            }
        }
    }
    if messageText.isEmpty || hasFormattedDate {
        result.singleLine()
    }
    return result
}

extension ChatListPreviewText {
    public func loomModel(icons: Bool = false) -> Value {
        let marks: [Value] = coalescedMarks.compactMap { mark in
            var fields: [String: Value] = ["offset": .int(mark.location), "length": .int(mark.length)]
            switch mark.style {
            case .service: fields["kind"] = .string("service")
            case .draft: fields["kind"] = .string("draft")
            case .peer: fields["kind"] = .string("peer")
            case .italic: fields["kind"] = .string("italic")
            case .mono: fields["kind"] = .string("mono")
            case .strike: fields["kind"] = .string("strike")
            case let .emoji(fileId, text, _):
                fields["kind"] = .string("emoji")
                fields["id"] = .string(String(fileId))
                fields["fallback"] = .string(text)
            case .icon:
                guard icons else { return nil }
                fields["kind"] = .string("icon")
            case .date:
                return nil
            }
            return .record(LoomRecord(fields))
        }
        return .record(["text": .string(text), "marks": .list(marks), "serviceInk": .bool(theme.chatList.grayTextColor == theme.colors.grayText)])
    }
}
