import Cocoa
import ChatPermissions
import CoreText
import TGUIKit
import ColorPalette
import Postbox
import TelegramCore
import SwiftSignalKit
import DateUtils
import TelegramContext
import Localization
import PremiumStatusViews
import TelegramTheme
import TelegramUtils
import MessageUtils
import MessageTextUtils
import ShortPeerRow
import InputDataUI
import InputView
import TelegramMediaResources
import LoomCore
import LoomTelegram
import LoomUI
import InAppSettings
import AvatarUI
import InlineStickerLayer
import LottiePlayer
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import ChatHistoryModel

enum ChatListLoomRows {
    static func key(_ id: UIChatListEntryId) -> String {
        switch id {
        case let .chatId(itemId, peerId, index):
            return "c\(itemKey(itemId)).\(peerId.toInt64()).\(index)"
        case let .groupId(group):
            switch group {
            case .root: return "g0"
            case .archive: return "g1"
            }
        case let .forum(peerId): return "f\(peerId.toInt64())"
        case .empty: return "empty"
        case .loading: return "loading"
        case .systemDeprecated: return "deprecated"
        case .sharedFolderUpdated: return "folderUpdated"
        case .space: return "space"
        case .suspicious: return "suspicious"
        case .birthdays: return "birthdays"
        case .grace: return "grace"
        case .custom: return "custom"
        case .auction: return "auction"
        case let .htmlDemo(id): return "html.\(id)"
        case .aiAssistant: return "aiAssistant"
        case let .aiChat(id): return "aiChat.\(id)"
        }
    }

    static func selectionKey(_ id: UIChatListEntryId, folderId: Int32) -> String {
        if case let .chatId(itemId, peerId, _) = id {
            return key(.chatId(itemId, peerId, folderId))
        }
        return key(id)
    }

    private static func itemKey(_ id: EngineChatList.Item.Id) -> String {
        switch id {
        case let .chatList(peerId): return "p\(peerId.toInt64())"
        case let .forum(threadId): return "t\(threadId)"
        }
    }

    static func isNative(_ entry: UIChatListEntry) -> Bool {
        if case .chat = entry { return true }
        return false
    }

    enum Route: Equatable {
        case chat
        case synthetic
        case archive
        case space
        case state
        case none
    }

    static func route(_ entry: UIChatListEntry) -> Route {
        switch entry {
        case .chat:
            return .chat
        case let .group(_, group, _, _, _, _, _):
            return group.id == .root ? .none : .archive
        case .space:
            return .space
        case .aiAssistant, .aiChat, .htmlDemo:
            return .synthetic
        case .empty, .loading, .grace, .custom, .birthdays, .suspicious, .systemDeprecated, .sharedFolderUpdated, .auction:
            return .state
        }
    }

    struct Synthetic: Equatable {
        let title: String?
        let pinned: Bool
        let card: Bool
    }

    static func synthesized(_ entry: UIChatListEntry, messages: [Message]? = nil) -> (entry: UIChatListEntry, synthetic: Synthetic)? {
        func chat(_ peer: EnginePeer, _ preview: @autoclosure () -> [Message], readState: EnginePeerReadCounters?, appearMode: PeerListState.AppearMode = .normal, hideContent: Bool = false) -> UIChatListEntry {
            let shown = messages ?? preview()
            let index = ChatListIndex(pinningIndex: nil, messageIndex: shown.first.map { MessageIndex($0) } ?? MessageIndex.absoluteLowerBound())
            let item = EngineChatList.Item(id: .chatList(peer.id), index: .chatList(index), messages: shown.map { EngineMessage($0) }, readCounters: readState, isMuted: false, draft: nil, threadData: nil, renderedPeer: EngineRenderedPeer(peer: peer), presence: nil, hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: true, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
            return .chat(item, [], nil, filter: .allChats, generalStatus: nil, selectedForum: nil, appearMode: appearMode, hideContent: hideContent, folders: nil, communityCategories: [:], canPreviewChat: false, assistantReply: false)
        }
        switch entry {
        case let .aiAssistant(item):
            return (chat(item.peer, AIAssistantChatListRowItem.previewMessages(item), readState: AIAssistantChatListRowItem.readState(item)), Synthetic(title: nil, pinned: true, card: true))
        case let .aiChat(item, appearMode, hideContent):
            return (chat(item.peer, AIChatListRowItem.previewMessages(item), readState: AIChatListRowItem.readState(item), appearMode: appearMode, hideContent: hideContent), Synthetic(title: item.title, pinned: item.pinned != nil, card: false))
        case let .htmlDemo(_, id):
            guard let demo = ChatHTMLDemoHooks.shared.chatPreview(id) else { return nil }
            return (chat(EnginePeer(demo.peer), HTMLDemoChatListRowItem.previewMessages(demo), readState: nil), Synthetic(title: nil, pinned: false, card: false))
        default:
            return nil
        }
    }

    static func applySynthetic(_ record: Value, _ synthetic: Synthetic) -> Value {
        guard case var .record(fields) = record else { return record }
        if let title = synthetic.title {
            fields["title"] = .string(title)
            fields["label"] = nil
            fields["myNotes"] = nil
            fields["peerless"] = nil
        }
        fields["pinned"] = .bool(synthetic.pinned)
        fields["card"] = .bool(synthetic.card)
        fields["canMove"] = .bool(false)
        fields["tags"] = .list([])
        fields["tagLayout"] = nil
        fields["swipeLeading"] = .list([])
        fields["swipeTrailing"] = .list([])
        return .record(fields)
    }

    static let topicFiles = Atomic<[String: TelegramMediaFile]>(value: [:])

    private static let communityDropdownCache = Atomic<(key: String, image: CGImage)?>(value: nil)

    static func communityDropdownKey(_ palette: ColorPalette) -> String {
        "\(palette.name)|\(palette.isDark)"
    }

    static func communityDropdownImage(palette: ColorPalette) -> CGImage {
        let key = communityDropdownKey(palette)
        if let cached = communityDropdownCache.with({ $0 }), cached.key == key {
            return cached.image
        }
        let image = TelegramThemeHooks.shared.image(.iconCommunityAvatarDropdown).precomposed()
        _ = communityDropdownCache.swap((key, image))
        return image
    }

    final class AuctionGiftFiles {
        static let prefix = "gift."
        private static let registrations = Atomic<[ObjectIdentifier: [String: TelegramMediaFile]]>(value: [:])
        private var title: NSAttributedString?

        static func id(for file: TelegramMediaFile) -> String {
            prefix + String(file.fileId.id)
        }

        static func file(for id: String) -> TelegramMediaFile? {
            registrations.with { $0.values.lazy.compactMap { $0[id] }.first }
        }

        func update(title: NSAttributedString?) {
            guard self.title !== title else { return }
            self.title = title
            var files: [String: TelegramMediaFile] = [:]
            if let title {
                title.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: title.length)) { value, _, _ in
                    if let file = (value as? EmbeddedCustomEmojiAttributeValue)?.customEmojiAttribute?.file {
                        files[Self.id(for: file)] = file
                    }
                }
            }
            _ = Self.registrations.modify { current in
                var next = current
                next[ObjectIdentifier(self)] = files.isEmpty ? nil : files
                return next
            }
        }

        deinit {
            update(title: nil)
        }
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    static func rgba(_ color: NSColor) -> UInt32 {
        let c = color.usingColorSpace(.sRGB) ?? color
        let r = UInt32(max(0, min(255, Int(round(c.redComponent * 255)))))
        let g = UInt32(max(0, min(255, Int(round(c.greenComponent * 255)))))
        let b = UInt32(max(0, min(255, Int(round(c.blueComponent * 255)))))
        let a = UInt32(max(0, min(255, Int(round(c.alphaComponent * 255)))))
        return r << 24 | g << 16 | b << 8 | a
    }

    static func chipSpans(_ text: NSAttributedString, base: NSColor, block: NSColor?, avatarDecrease: CGFloat = 0, anyFile: Bool = false, uncolored: NSColor? = nil, leadingTopic: Bool = false, importedSignature: String? = nil) -> Value {
        let raw = text.string
        let length = raw.utf16.count
        guard length > 0 else { return .spans(.empty) }
        var string: NSString?
        var baseRGBA: UInt32?
        let blockColor: ColorRef? = block.map { .rgba(rgba($0)) }
        var plainResult: LoomParsedSpans?
        var out = ""
        var runs: [LoomRun] = []
        var location = 0
        text.enumerateAttributes(in: NSRange(location: 0, length: length)) { attributes, range, stop in
            if runs.count >= LoomSpans.maxSpans {
                stop.pointee = true
                return
            }
            let embedded = attributes[TextInputAttributes.embedded]
            let customEmoji = (embedded as? EmbeddedCustomEmojiAttributeValue)?.customEmojiAttribute
            let stars = (customEmoji?.file?.resource as? LocalBundleResource)?.name == XTR_ICON
            let fullRange = range.location == 0 && range.length == length
            var piece: String
            if let emojiText = customEmoji?.emoji {
                piece = emojiText
            } else if fullRange {
                piece = raw
            } else {
                let ns = string ?? {
                    let s = raw as NSString
                    string = s
                    return s
                }()
                piece = ns.substring(with: range)
            }
            var giftFont: NSFont?
            var emojiId: String? = (customEmoji != nil && !stars) ? String(customEmoji!.fileId) : nil
            if let item = embedded as? InlineStickerItem, case let .avatar(peer) = item.source {
                if let importedSignature {
                    emojiId = avatarEmojiPrefix + signatureAvatarPrefix + importedSignature
                } else {
                    emojiId = avatarEmojiPrefix + "\(Int(avatarDecrease)).\(peer.id.toInt64())"
                }
                piece = clown
            } else if emojiId != nil, let emoji = customEmoji {
                if let file = emoji.file {
                    if anyFile {
                        emojiId = AuctionGiftFiles.id(for: file)
                        giftFont = attributes[.font] as? NSFont
                    } else if file.mimeType.hasPrefix("bundle/") {
                        emojiId = bundledTopicEmojiID(file)
                    }
                }
                if piece.isEmpty { piece = clown }
            }
            let n = piece.utf16.count
            guard n > 0 else { return }
            var run = LoomRun(location: location, length: n)
            if let color = (attributes[.foregroundColor] as? NSColor) ?? uncolored, color !== base, color != base {
                let value = rgba(color)
                let baseValue = baseRGBA ?? {
                    let v = rgba(base)
                    baseRGBA = v
                    return v
                }()
                if value != baseValue { run.color = .rgba(value) }
            }
            if let emojiId, !emojiId.isEmpty {
                run.emoji = leadingTopic ? ShiftedTopicInlineMedia.prefix + emojiId : emojiId
            }
            if let font = attributes[.font] as? NSFont, font !== defaultPreviewFont {
                let traits = font.fontDescriptor.symbolicTraits
                if traits.contains(.italic) { run.italic = true }
                if traits.contains(.bold) { run.weight = spanWeight(font) }
                if font.isFixedPitch { run.mono = true }
            }
            if let giftFont {
                run.size = Double(giftFont.pointSize)
                run.weight = "regular"
            }
            if (attributes[.strikethroughStyle] as? NSNumber)?.boolValue == true { run.strike = true }
            if attributes[TextInputAttributes.spoiler] != nil { run.spoiler = true }
            if let blockColor {
                run.background = blockColor
                run.block = true
            }
            if fullRange && run.isPlain {
                plainResult = LoomParsedSpans(plain: piece)
                return
            }
            if location == 0 { out = piece } else { out += piece }
            location += n
            runs.append(run)
        }
        if let plainResult { return .spans(plainResult) }
        return runs.isEmpty ? .spans(.empty) : .spans(LoomParsedSpans(LoomRichText(string: out, runs: runs)))
    }

    private struct TopicSpans {
        var string = ""
        var runs: [LoomRun] = []
        private var length = 0

        mutating func append(_ text: String, color: ColorRef? = nil, emoji: String? = nil) {
            guard !text.isEmpty, runs.count < LoomSpans.maxSpans else { return }
            let count = text.utf16.count
            var run = LoomRun(location: length, length: count)
            run.color = color
            run.emoji = emoji
            runs.append(run)
            string += text
            length += count
        }

        mutating func append(_ spans: LoomParsedSpans) {
            let rich = spans.rich
            let text = rich.string as NSString
            for run in rich.runs.prefix(LoomSpans.maxSpans - runs.count) {
                var shifted = run
                shifted.location = length
                runs.append(shifted)
                string += text.substring(with: run.range)
                length += run.length
            }
        }

        func value(selected: Bool = false) -> Value {
            if string.isEmpty { return .spans(.empty) }
            let styled = selected ? runs.map { run in
                var run = run
                run.color = nil
                return run
            } : runs
            return .spans(LoomParsedSpans(LoomRichText(string: string, runs: styled)))
        }
    }

    private static func bundledTopicEmojiID(_ file: TelegramMediaFile) -> String {
        let id = "topic." + file.resource.id.stringRepresentation
        _ = topicFiles.modify { current in
            var next = current.count > 512 ? [:] : current
            next[id] = file
            return next
        }
        return id
    }

    private static func topicEmojiID(_ topic: EngineChatList.ForumTopicData, message: Message, avatarDecrease: Int) -> String? {
        if let threadPeer = topic.threadPeer {
            return avatarEmojiPrefix + "\(avatarDecrease).\(threadPeer.id.toInt64())"
        }
        if let fileId = topic.iconFileId {
            let file = message.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
            if (file?.resource as? LocalBundleResource)?.name == XTR_ICON { return nil }
            if let file, file.mimeType.hasPrefix("bundle/") { return bundledTopicEmojiID(file) }
            return String(fileId)
        }
        return bundledTopicEmojiID(ForumUI.makeIconFile(title: topic.title, iconColor: topic.iconColor, isGeneral: topic.id == 1))
    }

    private static func isFastTrack(_ topic: EngineChatList.ForumTopicData, displaysAsTabs: Bool?) -> Bool {
        topic.isUnread && topic.threadPeer == nil && displaysAsTabs == false
    }

    static func fastTrackTopic(in entry: UIChatListEntry, context: any AccountContextProtocol) -> (peerId: PeerId, threadId: Int64)? {
        guard case let .chat(item, _, _, _, _, _, _, hideContent, folders, _, _, _) = entry,
              !hideContent, context.layout != .minimisize,
              let topic = item.topForumTopicItems.first, let message = item.messages.first?._asMessage(),
              isFastTrack(topic, displaysAsTabs: message.peers[message.id.peerId]?.displayForumAsTabs(splitState: context.layout)) else { return nil }
        if folders?.showTags == true, let peer = item.renderedPeer.chatMainPeer?._asPeer(),
           !matchingFolderTags(entry, peer: peer, context: context).isEmpty {
            return nil
        }
        return (message.id.peerId, topic.id)
    }

    private static func addTopicPreview(to fields: inout LoomRecord, message: Message, first: EngineChatList.ForumTopicData, remaining: ArraySlice<EngineChatList.ForumTopicData>, draft: EngineChatList.Draft?, width: CGFloat, context: any AccountContextProtocol) {
        let colors = theme.colors
        let font = NSFont.normal(.text)
        let displaysAsTabs = message.peers[message.id.peerId]?.displayForumAsTabs(splitState: context.layout)
        let fastTrack = isFastTrack(first, displaysAsTabs: displaysAsTabs)
        let primary = ColorRef.rgba(rgba(colors.text))
        let title = clown + " " + first.effectiveTitle
        let titleWidth = NSAttributedString(string: title, attributes: [.font: font]).sizeFittingWidth(.greatestFiniteMagnitude).width
        let limit = max(0, Int((width - 10) / (titleWidth / CGFloat(title.utf16.count)) - 3))
        let shortened = title.prefixWithDots(limit)
        let hasIcon = shortened.hasPrefix(clown)
        let titleText = (hasIcon && first.threadPeer != nil ? " " : "") + (hasIcon ? String(shortened.dropFirst()) : shortened)

        var main = TopicSpans()
        if hasIcon, let emoji = topicEmojiID(first, message: message, avatarDecrease: 0) {
            main.append(clown, emoji: fastTrack ? ShiftedTopicInlineMedia.prefix + emoji : emoji)
        }
        main.append(titleText, color: primary)
        main.append("\n")

        let authorPrefix: String
        if let author = message.author, !(message.media.first is TelegramMediaAction) {
            let name = author.id == context.peerId ? L.unscoped.you : author.compactDisplayTitle
            authorPrefix = "\(name): "
        } else {
            authorPrefix = ""
        }
        main.append(authorPrefix, color: primary)
        let preview = ChatListLockdownPreview.text(chatListText(account: context.account, for: message, draft: draft, isPremium: context.isPremium), message: message, draft: draft).previewPrefix(lines: 2)
        if case let .spans(spans) = chipSpans(preview, base: colors.grayText, block: nil, leadingTopic: fastTrack) { main.append(spans) }

        let textWidth = max(1, width - 20)
        let metrics = NSMutableAttributedString(string: (hasIcon ? clown : "") + titleText + "\n" + authorPrefix, attributes: [.font: font])
        metrics.append(preview)
        if fastTrack && hasIcon {
            metrics.addAttribute(TextInputAttributes.embedded, value: true, range: NSRange(location: 0, length: clown.utf16.count))
        }
        let shape = TextSystem.shapeAttributedParagraph(metrics, width: textWidth, lineLimit: 2)
        let firstLine = shape.lines.first?.frame ?? .zero
        fields["chips"] = main.value()
        fields["chipsActive"] = main.value(selected: true)
        fields["chipsBlock"] = .bool(fastTrack)
        fields["chipsSelectedTruncation"] = .bool(displaysAsTabs == true || first.threadPeer != nil)
        fields["chipsWidth"] = .double(Double(textWidth))
        fields["chipsTop"] = .double(Double(TextSystem.singleLineHeight(for: .medium(.title)) - 16))

        if fastTrack, let lastLine = shape.lines.last {
            let rects = ChatListTopicBlock.rects(for: shape.lines.map(\.frame))
            let blockWidth = rects.map(\.width).max() ?? 0
            let blockName = ChatListTopicBlock.name(rects: rects, palette: hex(colors.grayText))
            fields["chipsBlockImage"] = .record([
                "name": .string(blockName), "width": .double(blockWidth), "height": .double(lastLine.frame.maxY - firstLine.minY + 5),
                "hitHeight": .double(lastLine.frame.maxY + 2), "label": .string(TGUIKitAccessibility.spokenText(metrics))
            ])
        }

        if !remaining.isEmpty, width - firstLine.width > 40 {
            var more = TopicSpans()
            for topic in remaining {
                if let emoji = topicEmojiID(topic, message: message, avatarDecrease: 5) { more.append(clown, emoji: emoji) }
                more.append(topic.effectiveTitle, color: topic.isUnread ? primary : nil)
                more.append(" ", color: .rgba(0x000000ff))
            }
            fields["chipsMore"] = more.value()
            fields["chipsMoreActive"] = more.value(selected: true)
            fields["chipsMoreWidth"] = .double(Double(width - 15 - firstLine.width))
            fields["chipsMoreX"] = .double(Double(firstLine.maxX + 6))
            fields["chipsMoreY"] = .double(Double(firstLine.minY - firstLine.height + 2))
        }
    }

    static func embeddedAuthors(_ item: EngineChatList.Item) -> [Peer] {
        var peers = item.topForumTopicItems.compactMap { $0.threadPeer?._asPeer() }
        if let message = item.messages.first?._asMessage(), let sender = ChatListMessageSender.resolve(message), sender.importedSignature == nil {
            peers.append(sender.peer)
        }
        return peers
    }

    static let avatarEmojiPrefix = "avatar."
    static let signatureAvatarPrefix = "signature."

    static func senderSpans(_ name: String, author: Peer?, importedSignature: String? = nil) -> LoomParsedSpans {
        let nameLength = name.utf16.count
        if let author {
            let clownLength = clown.utf16.count
            var avatarRun = LoomRun(location: 0, length: clownLength)
            avatarRun.emoji = avatarEmojiPrefix + (importedSignature.map { signatureAvatarPrefix + $0 } ?? String(author.id.toInt64()))
            var runs: [LoomRun] = [avatarRun, LoomRun(location: clownLength, length: 1)]
            if nameLength > 0 { runs.append(LoomRun(location: clownLength + 1, length: nameLength)) }
            return LoomParsedSpans(LoomRichText(string: clown + " " + name, runs: runs))
        }
        guard nameLength > 0 else { return .empty }
        return LoomParsedSpans(plain: name)
    }

    private static let textWidths = Atomic<[String: CGFloat]>(value: [:])

    static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        if let width = textWidths.with({ $0["\(font.pointSize):" + text] }) { return width }
        let width = ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
        _ = textWidths.modify { current in
            var next = current.count > 256 ? [:] : current
            next["\(font.pointSize):" + text] = width
            return next
        }
        return width
    }

    private static func legacyLineWidth(_ text: String, font: NSFont) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)))
    }

    private static func legacyBadgeWidth(_ text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let font = NSFont.medium(.small)
        let lineHeight = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        return max(lineHeight + floor(lineHeight * 0.12) + 7, legacyLineWidth(text, font: font) + 8)
    }

    private static func titleStatusGap(peer: Peer, accountPeerId: PeerId, mark: String, statusWidth: CGFloat?) -> CGFloat {
        var reserved: CGFloat = 0
        if peer.id != accountPeerId {
            for left in [false, true] {
                if let size = PremiumStatusControl.controlSize(peer, false, left: left) {
                    reserved += size.width + 4
                }
            }
        }
        if let statusWidth { return reserved - statusWidth - 3 }
        switch mark {
        case "icon.peerVerified": return reserved - theme.icons.verifyDialog.backingSize.width - 3
        case "icon.peerScam": return reserved - theme.icons.scam.backingSize.width - 3
        case "icon.peerFake": return reserved - theme.icons.fake.backingSize.width - 3
        case "icon.peerPremium": return reserved - 16 - 3
        default: return reserved
        }
    }

    private static func titleStateGap(state: String, closedTopic: Bool, showsLock: Bool, message: Message?, read: Bool, accountPeerId: PeerId) -> CGFloat {
        var reserved: CGFloat = closedTopic ? 10 : 0
        if let message, !message.flags.contains(.Incoming), message.id.peerId != accountPeerId {
            reserved += read ? 20 : 12
        }
        if showsLock { return reserved - theme.icons.chatlist_forum_closed_topic.backingSize.width - 4 }
        switch state {
        case "icon.chatListRead": return reserved - theme.icons.outgoingMessageImage.backingSize.width - 4 - 2
        case "icon.chatListSent": return reserved - theme.icons.outgoingMessageImage.backingSize.width - 4
        case "icon.chatListSending": return reserved - theme.icons.sendingImage.backingSize.width - 4
        case "icon.chatListFailed": return reserved - theme.icons.errorImage.backingSize.width - 4
        default: return reserved
        }
    }

    static func avatarPeers(_ item: EngineChatList.Item) -> [Peer] {
        guard let peer = item.renderedPeer.chatMainPeer?._asPeer() else { return [] }
        if peer.isMonoForum, let main = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer(), main.id != peer.id {
            return [peer, main]
        }
        return [peer]
    }

    static func isAd(_ entry: UIChatListEntry) -> Bool {
        if case let .chat(_, _, addition, _, _, _, _, _, _, _, _, _) = entry { return addition != nil }
        return false
    }

    private struct TagWidthKey: Hashable {
        let text: String
        let font: NSFont
    }

    private static let tagWidths = Atomic<[TagWidthKey: CGFloat]>(value: [:])

    private static let tagRecordShape = LoomShape.of(sorted: ["color", "fill", "invertOnSelection", "selectedSpans", "spans", "text", "width"])
    private static let folderTagOverflowColor = 7

    static func applyFolderTagTheme(_ theme: inout LoomTheme, presentation: TelegramPresentationTheme) {
        theme.nativeFonts["chatListFolderTag"] = presentation.fonts.bold(10)
        let palette = presentation.colors
        for index in 0...folderTagOverflowColor {
            let fill = palette.parent.isMonochrome ? palette.grayForeground : folderTagAccent(index, palette: palette).withAlphaComponent(0.1)
            theme.colors[folderTagFill(index)] = fill.cgColor
        }
    }

    private static func folderTagAccent(_ index: Int, palette: ColorPalette) -> NSColor {
        index == folderTagOverflowColor ? palette.grayIcon : palette.peerColors(index).bottom
    }

    private static func folderTagFill(_ index: Int) -> String {
        "chatListFolderTagFill.\(index)"
    }

    private static func matchingFolderTags(_ entry: UIChatListEntry, peer: Peer, context: any AccountContextProtocol) -> [ChatListFilter] {
        guard case let .chat(item, _, _, filter, _, _, _, _, folders, communityCategories, _, _) = entry,
              let folders, folders.showTags, context.layout != .minimisize else { return [] }
        return folders.tabs.filter { tab in
            tab != filter && tab.data?.color != nil
                && tab.contains(peer, groupId: .root, isRemovedFromTotalUnreadCount: item.isMuted,
                                isUnread: item.readCounters?.count != 0, isContact: item.isContact, communityCategories: communityCategories)
        }
    }

    private static func tagRecords(_ folders: [ChatListFilter], availableWidth: CGFloat, context: any AccountContextProtocol) -> (items: [Value], layout: Value) {
        let palette = theme.colors
        let monochrome = palette.parent.isMonochrome
        let font = NSFont.bold(10)
        let invertOnSelection = context.layout != .single && !palette.hasSubtleListSelection
        var tags: [Value] = []
        for tab in folders {
            guard let color = tab.data?.color else { continue }
            let index = abs(Int(color.rawValue) % Self.folderTagOverflowColor)
            let foreground = monochrome ? palette.text : folderTagAccent(index, palette: palette)
            let title = tab.title.uppercased()
            var spans: Value = .spans(.empty)
            var selectedSpans: Value = .null
            let width: CGFloat
            if !tab.entities.isEmpty {
                let attr = NSMutableAttributedString()
                attr.append(string: title, color: foreground, font: font)
                InlineStickerItem.apply(to: attr, associatedMedia: [:], entities: tab.entities, isPremium: context.isPremium)
                spans = self.spans(attr, base: foreground, staticEmoji: !tab.enableAnimations)
                if !tab.enableAnimations { selectedSpans = self.spans(attr, base: foreground) }
                width = tagWidth(attr.string, font: font)
            } else {
                let key = TagWidthKey(text: title, font: font)
                if let cached = tagWidths.with({ $0[key] }) {
                    width = cached
                } else {
                    let measured = tagWidth(title, font: font)
                    _ = tagWidths.modify { current in
                        var next = current.count > 256 ? [:] : current
                        next[key] = measured
                        return next
                    }
                    width = measured
                }
            }
            tags.append(tagRecord(title, foreground: foreground, colorIndex: index, invertOnSelection: invertOnSelection,
                                  spans: spans, selectedSpans: selectedSpans, width: width))
        }
        let overflow = tagRecord("", foreground: monochrome ? palette.text : palette.grayIcon,
                                 colorIndex: folderTagOverflowColor, invertOnSelection: invertOnSelection)
        return (tags, .record(["availableWidth": .double(Double(availableWidth)), "overflow": overflow]))
    }

    private static func tagCaptionWidth(_ title: String, font: NSFont, width: CGFloat) -> CGFloat {
        let text = NSAttributedString(string: title, attributes: [.font: font])
        return TextSystem.shapeAttributedText(text, maxWidth: max(1, width), alignment: .natural, lineLimit: 1)?.size.width ?? 0
    }

    private static func tagWidth(_ title: String, font: NSFont) -> CGFloat {
        let text = NSAttributedString(string: title, attributes: [.font: font])
        return TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural)?.size.width ?? 0
    }

    private static func tagRecord(_ title: String, foreground: NSColor, colorIndex: Int, invertOnSelection: Bool,
                                  spans: Value = .spans(.empty), selectedSpans: Value = .null, width: CGFloat = 0) -> Value {
        .record(LoomRecord(shape: tagRecordShape, values: [.string(hex(foreground)), .string(folderTagFill(colorIndex)),
                                                         .bool(invertOnSelection), selectedSpans, spans, .string(title), .double(Double(width))]))
    }

    static let mediaPreviewPrefix = "chatlist-preview:"
    static let previewMediaSize = CGSize(width: 16, height: 16)
    static let previewMediaLimit = 3

    static func previewMediaName(row: String, index: Int, message: Message, media: Media) -> String {
        let id = message.id
        let mediaKey = media.id.map { "\($0.namespace).\($0.id)" } ?? ""
        let concealment = message.isMediaSpoilered ? "concealed" : "visible"
        return "\(mediaPreviewPrefix)\(row)#\(index)#\(id.peerId.toInt64()).\(id.namespace).\(id.id).\(message.stableVersion).\(mediaKey).\(concealment)"
    }

    struct PreviewMediaTarget: Equatable {
        let row: String
        let index: Int
    }

    static func parsePreviewMediaName(_ name: String) -> PreviewMediaTarget? {
        guard name.hasPrefix(mediaPreviewPrefix) else { return nil }
        let fields = name.dropFirst(mediaPreviewPrefix.count).split(separator: "#", maxSplits: 2)
        guard fields.count == 3, let index = Int(fields[1]), index >= 0, index < previewMediaLimit else { return nil }
        return PreviewMediaTarget(row: String(fields[0]), index: index)
    }

    static func matchingPreviewMedia(for name: String, messages: (String) -> [Message]?) -> (message: Message, media: Media)? {
        guard let target = parsePreviewMediaName(name), let rowMessages = messages(target.row) else { return nil }
        let previews = chatListPreviewMedia(rowMessages, size: previewMediaSize, limit: target.index + 1)
        guard previews.indices.contains(target.index) else { return nil }
        let preview = previews[target.index]
        guard name == previewMediaName(row: target.row, index: target.index, message: preview.message, media: preview.media) else { return nil }
        return (preview.message, preview.media)
    }

    static func previewMediaItem(for name: String, account: Account, messages: (String) -> [Message]?) -> LoomMediaImages.Item? {
        guard let match = matchingPreviewMedia(for: name, messages: messages) else { return nil }
        return chatListMediaPreviewItem(account: account, message: match.message, media: match.media)
    }

    private static let chatRecordShape = LoomShape.of(sorted: [
        "activity", "archived", "assistant", "avatar", "badge", "badgeMuted", "badgeWidth", "call", "canDrop", "canMove",
        "canPreview", "closed", "community", "compact", "date", "dateContext", "forum", "forumOpen", "forumSelected", "gram",
        "hidden", "iconSize", "iconY", "id", "inset", "kind", "label", "live", "liveTop", "mark", "mediaPreviews", "mention", "miniApp",
        "miniAppButton", "miniAppTextWidth", "monoforum", "muted", "myNotes", "next", "online", "peerId", "pinned", "poll",
        "reaction", "ring", "secret", "sender", "senderMax", "stack", "star", "state", "status", "statusWidth",
        "storyReply", "swipeLeading", "swipeTrailing", "tagLayout", "tags", "text", "timer", "title", "titleAdornmentGap", "titleColor",
        "titleDateGap", "titleGap", "topic", "topicIcon", "topicMax", "topics", "typing",
    ])

    private static let archiveRecordShape = LoomShape.of(sorted: [
        "animate", "archiveHidden", "avatar", "badgeMuted", "call", "collapsed", "community", "compact", "date", "height",
        "hidden", "id", "kind", "live", "liveTop", "next", "online", "peerId", "stack", "star", "stories", "swipeLeading",
        "swipeTrailing", "text", "timer", "topicIcon", "unreadCount",
    ])

    static let stubRecordShape = LoomShape.of(sorted: ["height", "id", "kind"])
    static let spaceRecordShape = LoomShape.of(sorted: ["id", "kind"])

    static func record(_ entry: UIChatListEntry, key: String, groupId: EngineChatList.Group, savedMessages: Bool = false, context: any AccountContextProtocol, width: CGFloat = 0, dates: DateCache? = nil, topicsOverride: Bool? = nil,
                       previousFolderTagTopicWidth: CGFloat = 0, ignoresDraft: Bool = false) -> Value? {
        guard case let .chat(item, activities, addition, _, _, selectedForum, appearMode, hideContent, _, _, canPreview, assistantReply) = entry else { return nil }
        let renderedPeer = item.renderedPeer
        guard let peer = renderedPeer.chatMainPeer?._asPeer() else {
            return peerlessRecord(entry, key: key, groupId: groupId, context: context)
        }
        var thread: (id: Int64, data: MessageHistoryThreadData)?
        if case let .forum(threadId) = item.id, let data = item.threadData {
            thread = (threadId, data)
        }
        let isTopic = thread != nil
        var ring = ""
        let live = !isTopic && item.storyStats?.hasLiveItems == true && peer.id != context.peerId
        if !isTopic, let stats = item.storyStats, stats.totalCount > 0, peer.id != context.peerId {
            ring = "chatlist-ring:\(stats.totalCount):\(stats.unseenCount):\(stats.hasUnseenCloseFriends ? 1 : 0)\(TelegramUtilsHooks.shared.peerIsForum(peer) ? "f" : "")\(live ? "l" : "")"
        }
        let messages = item.messages.map { $0._asMessage() }
        let message = messages.first
        let isSecret = renderedPeer.peers[renderedPeer.peerId]?._asPeer() is TelegramSecretChat
        let colors = theme.colors

        var draft = ignoresDraft ? nil : item.draft
        if let channel = peer as? TelegramChannel, !channel.hasPermission(.sendSomething) { draft = nil }
        if draft?.text.isEmpty == true { draft = nil }

        let title: Value
        let avatar: String
        var myNotes: Value = .null
        var topicIcon = ""
        if let thread {
            title = .string(thread.data.info.title)
            avatar = ""
            topicIcon = ":\(thread.data.info.icon ?? 0):\(thread.data.info.iconColor):\(thread.id == 1 ? 1 : 0):" + thread.data.info.title
        } else if savedMessages, peer.id == context.peerId {
            title = .null
            myNotes = .bool(true)
            avatar = ChatListLoomLibrary.myNotesAvatar
        } else if peer.id.isAnonymousSavedMessages {
            title = .string(peer.displayTitle)
            avatar = ChatListLoomLibrary.hiddenAuthorAvatar
        } else if peer.id == context.peerId {
            title = .null
            myNotes = .bool(false)
            avatar = ChatListLoomLibrary.savedAvatar
        } else if peer.id == repliesPeerId {
            title = .string(peer.displayTitle)
            avatar = ChatListLoomLibrary.repliesAvatar
        } else if peer.isMonoForum, let main = renderedPeer.chatOrMonoforumMainPeer?._asPeer() {
            title = .string(main.displayTitle)
            avatar = LoomPeerAvatars.name(peer.id)
        } else {
            title = .string(peer.displayTitle)
            avatar = LoomPeerAvatars.name(peer.id)
        }
        let timer: Value = !isTopic ? item.autoremoveTimeout.map { .record(["seconds": .int(Int($0))]) } ?? .string("") : .string("")

        var date = ""
        if let message {
            let timestamp = Int32(clamping: Int64(TimeInterval(message.timestamp) - context.timeDifference))
            date = dates?.format(timestamp) ?? DateUtils.string(forMessageListDate: timestamp)
        }

        let closedTopic = thread?.data.isClosed == true
        let closed = draft == nil && message != nil && closedTopic
        let state = closed ? "" : outgoingState(item: item, message: message, draft: draft, peer: peer, threadData: thread?.data, context: context)

        let hasGram = chatListHasUnreadIncomingGramTransfer(messages, readState: item.readCounters, accountPeerId: context.peerId)
        let mention = item.hasUnseenMentions && !hasGram
        let reaction = item.hasUnseenReactions && !hasGram
        let poll = item.hasUnseenPollVotes && !hasGram
        let badge = badgeText(item, messages: messages, context: context)
        let label: Value
        if case let .string(titleText) = title {
            label = .string(badge != "" && badge != " " ? "\(titleText), \(badge)" : titleText)
        } else {
            label = .null
        }
        let badgeWidth = legacyBadgeWidth(badge)
        let miniApp = !isTopic && peer.botInfo?.flags.contains(.hasWebApp) == true && (item.readCounters?.count ?? 0) == 0 && !hasGram && context.layout != .minimisize
        let miniAppCaption = miniApp ? ChatListMiniAppCaption() : nil
        let miniAppWidth = miniAppCaption?.size.width ?? 0
        let pinned = addition == nil && entry.index.pinningIndex != nil
        let inset: CGFloat = isTopic ? (appearMode == .short ? 35 : 50) : 70
        let folderTags = isTopic ? [] : matchingFolderTags(entry, peer: peer, context: context)
        let topics = topicsOverride != false && message != nil && !item.topForumTopicItems.isEmpty && !hideContent && context.layout != .minimisize && folderTags.isEmpty
        let isForum = TelegramUtilsHooks.shared.peerIsForum(peer)
        let opensForum = isForum && !isTopic && !peer.displayForumAsTabs(splitState: context.layout)
        let storyReply = !opensForum && messages.contains(where: { $0.storyAttribute != nil })
        let mediaPreviews: [Value]
        if draft == nil, !isSecret, item.topForumTopicItems.isEmpty {
            mediaPreviews = chatListPreviewMedia(messages, size: previewMediaSize, limit: previewMediaLimit).enumerated().map { index, preview in
                let video = preview.media as? TelegramMediaFile
                return .record([
                    "image": .string(previewMediaName(row: key, index: index, message: preview.message, media: preview.media)),
                    "play": .bool(video.map { !$0.isAnimated } ?? false),
                    "protected": .bool(preview.message.containsSecretMedia || preview.message.isCopyProtected() || preview.message.paidContent != nil),
                    "spoiler": .bool(preview.message.isMediaSpoilered),
                ])
            }
        } else {
            mediaPreviews = []
        }
        var senderSpans = LoomParsedSpans.empty
        var senderName = ""
        var topic = ""
        if !topics, let message, !(peer is TelegramUser), !peer.isChannel, draft == nil, !(message.extendedMedia is TelegramMediaAction),
           let sender = ChatListMessageSender.resolve(message) {
            let author = sender.peer
            var name = author.id == context.account.peerId ? L.chatList.you : author.displayTitle
            if let data = item.forumTopicData, isForum {
                topic = data.title
            } else if peer.isCommunity, let child = message.peers[message.id.peerId], child.id != peer.id {
                name = author.compactDisplayTitle
                topic = child.displayTitle
            }
            senderName = name
            senderSpans = ChatListLoomRows.senderSpans(name, author: author.id != context.account.peerId && !isTopic ? author : nil, importedSignature: sender.importedSignature)
        }

        var psaType: String?
        var adText: String?
        var sponsored = false
        if let addition {
            switch addition.item.promoInfo.content {
            case let .psa(type, text):
                psaType = type
                adText = text
            case .proxy:
                sponsored = true
            }
        }
        let dateContext: Value = draft != nil || addition != nil ? .record([
            "hasDraft": .bool(draft != nil),
            "psaType": psaType.map(Value.string) ?? .null,
            "sponsored": .bool(sponsored),
        ]) : .null
        let text: NSAttributedString
        if topics {
            text = NSAttributedString()
        } else if addition != nil, message == nil {
            text = NSAttributedString(string: adText ?? "").previewPrefix(lines: 2).trimmed
        } else {
            text = ChatListLockdownPreview.text(chatListText(account: context.account, for: message, messagesCount: messages.count, renderedPeer: renderedPeer, draft: draft, folder: false, applyUserName: false, isPremium: context.isPremium), message: message, draft: draft).previewPrefix(lines: 2).trimmed
        }

        let channel = peer as? TelegramChannel
        let community = !isTopic && channel?.linkedCommunityId != nil

        var online = false
        if !live, let presence = item.presence?._asPresence(), context.peerId != renderedPeer.peerId, renderedPeer.peerId != servicePeerId {
            let timestamp = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
            if case .online = relativeUserPresenceStatus(presence, timeDifference: context.timeDifference, relativeTo: Int32(clamping: Int64(timestamp))) {
                online = true
            }
        }

        var mark = ""
        var status = ""
        var statusWidth = 16
        if peer.id != context.peerId {
            if PremiumStatusControl.hasControl(peer, left: false) {
                if peer.emojiStatus != nil, !peer.isScam, !peer.isFake {
                    status = "peerStatus:\(peer.id.toInt64())"
                    statusWidth = Int(PremiumStatusControl.controlSize(peer, false, left: false)?.width ?? 16)
                } else if peer.isVerified {
                    mark = "icon.peerVerified"
                } else if peer.isScam {
                    mark = "icon.peerScam"
                } else if peer.isFake {
                    mark = "icon.peerFake"
                } else if peer.isPremium {
                    mark = "icon.peerPremium"
                }
            }
        }

        let muted = item.isMuted
        let monoforumCaption = peer.isMonoForum ? ChatListMonoForumCaption() : nil
        let titlePeer = renderedPeer.chatOrMonoforumMainPeer?._asPeer() ?? peer
        let stateIsRead = message.map { message in
            thread.map { $0.data.maxOutgoingReadId >= message.id.id } ?? isRead(peer: peer, message: message, readState: item.readCounters, context: context)
        } ?? false
        let adornmentGap = titleStatusGap(peer: titlePeer, accountPeerId: context.peerId, mark: mark, statusWidth: status.isEmpty ? nil : CGFloat(statusWidth))
            + titleStateGap(state: state, closedTopic: closedTopic, showsLock: closed, message: message, read: stateIsRead, accountPeerId: context.peerId)
            + (isSecret ? 10 - theme.icons.secretImage.backingSize.width - 2 : 0)
        let titleDateGap = draft != nil && addition == nil ? legacyLineWidth(date, font: .normal(.short)) : 0
        let swipes: (leading: Value, trailing: Value) = savedMessages ? (.list([]), .list([])) : ChatListChromeLoomLibrary.swipeOptions(entry: entry, groupId: groupId, context: context)
        var senderMax = 0.0
        var topicMax = 0.0
        if !topic.isEmpty {
            var used: CGFloat = 50
            if !badge.isEmpty {
                let size = NSAttributedString(string: badge, attributes: [.font: NSFont.medium(.small)]).size()
                used += max(ceil(size.height) + 7, ceil(size.width) + 8) + 5
            }
            used += CGFloat([mention || hasGram, reaction, poll, assistantReply].filter { $0 }.count) * 24
            if state == "icon.chatListRead" { used += 20 } else if state == "icon.chatListSent" || state == "icon.chatListSending" { used += 12 }
            let chatNameWidth = max(200, width) - 27 - used
            let senderLimit = chatNameWidth / 2 - 20
            let avatarWidth: CGFloat = senderSpans.count > 1 ? textWidth(clown + " ", font: .normal(.text)) : 0
            let senderWidth = min(senderLimit, textWidth(senderName, font: .normal(.text)) + avatarWidth)
            senderMax = Double(senderLimit)
            topicMax = Double(max(0, chatNameWidth - senderWidth - 20))
        }

        let tags: (items: [Value], layout: Value)
        var folderTagTopicWidth: CGFloat = 0
        if folderTags.isEmpty {
            tags = ([], .null)
        } else {
            var tagWidthBudget = max(200, width) - 27 - (inset - 20)
            if badgeWidth > 0 { tagWidthBudget -= badgeWidth + 5 }
            tagWidthBudget -= CGFloat([mention || hasGram, reaction, poll, assistantReply].filter { $0 }.count) * 24
            if let message, !message.flags.contains(.Incoming), message.id.peerId != context.peerId {
                let forumRead = isForum && (item.topForumTopicItems.first.map { $0.maxOutgoingReadMessageId <= message.id } ?? false)
                tagWidthBudget -= stateIsRead || forumRead ? 20 : 12
            }
            if draft == nil, !mediaPreviews.isEmpty {
                tagWidthBudget -= CGFloat(mediaPreviews.count) * 16 + 40
            }
            if !topic.isEmpty {
                let captionBudget = tagWidthBudget - 45 - previousFolderTagTopicWidth
                let font = NSFont.normal(.text)
                let sender = (senderSpans.count > 1 ? clown + " " : "") + senderName
                let senderWidth = tagCaptionWidth(sender, font: font, width: captionBudget / 2 - 20)
                folderTagTopicWidth = tagCaptionWidth(topic, font: font, width: captionBudget - senderWidth - 20)
                tagWidthBudget -= folderTagTopicWidth + 45
            }
            tags = tagRecords(folderTags, availableWidth: tagWidthBudget, context: context)
        }

        let visibleActivities = item.topForumTopicItems.isEmpty ? activities : []
        let activity = activityRecord(visibleActivities, peerId: renderedPeer.peerId, colors: colors)

        var fields = LoomRecord(shape: chatRecordShape, values: [
            activity,
            .bool(groupId != .root),
            .bool(assistantReply),
            .string(avatar),
            .string(badge),
            .bool(muted || (item.readCounters?.isMuted ?? false)),
            .double(Double(badgeWidth)),
            .bool(channel?.flags.contains(.hasActiveVoiceChat) == true && !live && !isTopic),
            .bool(peer.canSendMessage(false, threadData: thread?.data)),
            .bool(!isTopic || channel?.hasPermission(.pinMessages) == true),
            .bool(canPreview),
            .bool(closed),
            .bool(community),
            .bool(context.layout == .minimisize || hideContent),
            .string(date),
            dateContext,
            .bool(opensForum),
            .bool(isForum && !isTopic && selectedForum == peer.id),
            .bool(selectedForum != nil),
            .bool(hasGram),
            .bool(hideContent),
            .double(appearMode == .short ? 16 : 30),
            .double(appearMode == .short ? 12 : 15),
            .string(key),
            .double(Double(inset)),
            .string("chat"),
            label,
            .bool(live),
            .double(live ? Double(60 - floor(liveBadgeHeight * 0.7)) : 0),
            .string(mark),
            .list(mediaPreviews),
            .bool(mention),
            .bool(miniApp),
            miniAppCaption?.button(rowHeight: 70, margin: 9, pinned: pinned) ?? .null,
            .double(Double(miniAppWidth)),
            monoforumCaption?.record ?? .null,
            .bool(muted),
            myNotes,
            .string(""),
            .bool(online),
            .string(String(peer.id.toInt64())),
            .bool(pinned),
            .bool(poll),
            .bool(reaction),
            .string(ring),
            .bool(isSecret),
            .spans(senderSpans),
            .double(senderMax),
            .bool(peer.isCommunity),
            .bool(channel?.subscriptionUntilDate != nil && !isTopic),
            .string(state),
            .string(status),
            .int(statusWidth),
            .bool(storyReply),
            swipes.leading,
            swipes.trailing,
            tags.layout,
            .list(tags.items),
            spans(text, base: colors.grayText),
            timer,
            title,
            .double(Double(adornmentGap)),
            .string(isSecret ? hex(theme.chatList.secretChatTextColor) : "text"),
            .double(Double(titleDateGap)),
            .double(appearMode == .short ? 20 : 0),
            .string(topic),
            .string(topicIcon),
            .double(topicMax),
            .bool(topics),
            .string(activitySignature(visibleActivities)),
        ])
        if topics, let message, let first = item.topForumTopicItems.first {
            var reserved = badge.isEmpty ? (pinned ? 20 : 0) : badgeWidth + 5
            if mention || hasGram { reserved += 24 }
            if reaction { reserved += 24 }
            if assistantReply { reserved += 24 }
            if miniApp { reserved += miniAppWidth + 28 }
            let previewWidth = max(200, width) - 27 - reserved - (inset - 20)
            addTopicPreview(to: &fields, message: message, first: first, remaining: item.topForumTopicItems.dropFirst(), draft: draft, width: previewWidth, context: context)
        }
        if folderTagTopicWidth > 0 {
            fields["folderTagTopicWidth"] = .double(Double(folderTagTopicWidth))
        }
        if draft != nil, !ignoresDraft,
           let plain = record(entry, key: key, groupId: groupId, savedMessages: savedMessages, context: context, width: width, dates: dates,
                              topicsOverride: topicsOverride, previousFolderTagTopicWidth: previousFolderTagTopicWidth, ignoresDraft: true) {
            fields["withoutDraft"] = plain
        }
        return .record(fields)
    }

    static func peerlessRecord(_ entry: UIChatListEntry, key: String, groupId: EngineChatList.Group, context: any AccountContextProtocol) -> Value? {
        guard case let .chat(item, _, _, _, _, _, appearMode, hideContent, _, _, _, _) = entry else { return nil }
        let messages = item.messages.map { $0._asMessage() }
        let message = messages.first
        var date = ""
        if let message {
            date = DateUtils.string(forMessageListDate: Int32(clamping: Int64(TimeInterval(message.timestamp) - context.timeDifference)))
        }
        let text = ChatListLockdownPreview.text(chatListText(account: context.account, for: message, messagesCount: messages.count, renderedPeer: item.renderedPeer, draft: item.draft, folder: false, applyUserName: false, isPremium: context.isPremium), message: message, draft: item.draft).previewPrefix(lines: 2).trimmed
        let badge = badgeText(item, messages: messages, context: context)
        let swipes = ChatListChromeLoomLibrary.swipeOptions(entry: entry, groupId: groupId, context: context)
        return .record([
            "id": .string(key), "kind": .string("chat"), "next": .string(""), "peerId": .string(String(item.renderedPeer.peerId.toInt64())), "avatar": .string(""),
            "title": .string(""), "titleColor": .string("text"), "secret": .bool(false), "mark": .string(""), "status": .string(""), "statusWidth": .int(16),
            "muted": .bool(item.isMuted), "pinned": .bool(entry.index.pinningIndex != nil), "date": .string(date),
            "dateContext": item.draft == nil ? .null : .record(["hasDraft": .bool(true)]), "state": .string(outgoingState(item: item, message: message, draft: item.draft, peer: nil, threadData: nil, context: context)),
            "sender": .spans(.empty), "text": spans(text, base: theme.colors.grayText), "typing": .string(""), "badge": .string(badge), "badgeWidth": .double(Double(legacyBadgeWidth(badge))),
            "badgeMuted": .bool(item.isMuted || (item.readCounters?.isMuted ?? false)), "mention": .bool(item.hasUnseenMentions), "gram": .bool(false),
            "reaction": .bool(item.hasUnseenReactions), "poll": .bool(false), "assistant": .bool(false), "archived": .bool(groupId != .root), "call": .bool(false),
            "live": .bool(false), "monoforum": .null, "liveTop": .double(0), "star": .bool(false), "community": .bool(false), "timer": .string(""),
            "online": .bool(false), "compact": .bool(context.layout == .minimisize || hideContent), "ring": .string(""), "miniApp": .bool(false), "tags": .list([]),
            "canDrop": .bool(false), "storyTap": .bool(false), "topic": .string(""), "senderMax": .double(0), "topicMax": .double(0), "topics": .bool(false),
            "forum": .bool(false), "forumOpen": .bool(false), "topicIcon": .string(""), "closed": .bool(false), "inset": .double(70),
            "titleGap": .double(appearMode == .short ? 20 : 0), "iconSize": .double(30), "iconY": .double(15), "canMove": .bool(true),
            "stack": .bool(false), "hidden": .bool(hideContent), "peerless": .bool(true),
            "swipeLeading": swipes.leading, "swipeTrailing": swipes.trailing,
        ])
    }

    static func autohiddenRecord(key: String) -> Value {
        .record(LoomRecord(shape: stubRecordShape, values: [.double(1), .string(key), .string("pending")]))
    }

    static func hideStatus(_ entry: UIChatListEntry) -> ItemHideStatus? {
        switch entry {
        case let .chat(_, _, _, _, status, _, _, _, _, _, _, _): return status
        case let .group(_, group, _, status, _, _, _): return group.id != .root ? status : nil
        default: return nil
        }
    }

    static func archiveRecord(_ entry: UIChatListEntry, key: String, item legacyItem: ChatListRow, width: CGFloat, context: any AccountContextProtocol, dates: DateCache? = nil) -> Value? {
        guard case let .group(_, group, _, hideStatus, _, hideContent, storyState) = entry, group.id != .root else { return nil }
        guard let row = legacyItem as? ChatListRowItem else { return nil }
        if row.isAutohidden { return autohiddenRecord(key: key) }
        let stories: [Value] = storyState?.items.map {
            .record(["unseenCount": .int(Int($0.unseenCount)), "hasLiveItems": .bool($0.hasLiveItems)])
        } ?? []
        let compact = row.shouldHideContent
        let colors = theme.colors
        var date = ""
        if let message = group.topMessage?._asMessage() {
            let timestamp = Int32(clamping: Int64(TimeInterval(message.timestamp) - context.timeDifference))
            date = dates?.format(timestamp) ?? DateUtils.string(forMessageListDate: timestamp)
        }
        var text: NSAttributedString
        if group.items.count == 1 {
            let topMessage = group.topMessage?._asMessage()
            text = ChatListLockdownPreview.text(chatListText(account: context.account, for: topMessage, messagesCount: 1, folder: true), message: topMessage)
        } else {
            let string = NSMutableAttributedString(string: "")
            var isFirst = true
            var wasRead = false
            for item in group.items {
                guard let peer = item.peer.chatMainPeer?._asPeer() else { continue }
                let title = peer.compactDisplayTitle
                guard !title.isEmpty else { continue }
                if isFirst {
                    isFirst = false
                } else {
                    string.append(.initialize(string: ", ", color: !wasRead ? theme.chatList.textColor : theme.chatList.grayTextColor, font: .normal(.text)))
                }
                string.append(.initialize(string: title, color: item.isUnread ? theme.chatList.textColor : theme.chatList.grayTextColor, font: .normal(.text)))
                wasRead = !item.isUnread
            }
            text = string
        }
        if text.string.isEmpty, let storyState, !storyState.items.isEmpty {
            text = .initialize(string: L.chatList.archiveStoryCount(storyState.items.count), color: theme.chatList.grayTextColor, font: .normal(.text))
        }
        let preview = text.previewPrefix(lines: 2).trimmed
        let swipes = ChatListChromeLoomLibrary.swipeOptions(row)
        return .record(LoomRecord(shape: archiveRecordShape, values: [
            .bool(row.animateArchive),
            .bool(hideStatus.isHidden),
            .string(hideStatus.isHidden ? ChatListLoomLibrary.archiveHiddenAvatar : ChatListLoomLibrary.archiveAvatar),
            .bool(true),
            .bool(false),
            .bool(row.isCollapsed),
            .bool(false),
            .bool(compact),
            .string(date),
            .double(Double(row.height)),
            .bool(hideContent),
            .string(key),
            .string("archive"),
            .bool(false),
            .double(0),
            .string(""),
            .bool(false),
            .string(""),
            .bool(false),
            .bool(false),
            .list(stories),
            swipes.leading,
            swipes.trailing,
            spans(preview, base: colors.grayText),
            .string(""),
            .string(""),
            .int(Int(group.unreadCount)),
        ]))
    }

    static let ringPrefix = "chatlist-ring:"
    static let archiveLottiePrefix = "chatlist-archive:"

    static let communityStackCard: CGRect = {
        let fallback = CGRect(x: 1.0 / 6.0, y: 1.0 / 6.0, width: 2.0 / 3.0, height: 2.0 / 3.0)
        guard let rep = NSImage(named: "Icon_Community_AvatarStack")?.tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0) }) else { return fallback }
        let w = rep.pixelsWide, h = rep.pixelsHigh
        guard w > 1, h > 1 else { return fallback }
        var peak: CGFloat = 0
        for y in stride(from: 0, to: h, by: 2) {
            for x in stride(from: 0, to: w, by: 2) { peak = max(peak, rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) }
        }
        guard peak > 0 else { return fallback }
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in stride(from: 0, to: h, by: 2) {
            for x in stride(from: 0, to: w, by: 2) where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) >= peak * 0.9 {
                minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return fallback }
        return CGRect(x: CGFloat(minX) / CGFloat(w), y: CGFloat(minY) / CGFloat(h), width: CGFloat(maxX - minX) / CGFloat(w), height: CGFloat(maxY - minY) / CGFloat(h))
    }()

    static func badgeText(_ item: EngineChatList.Item, messages: [Message], context: any AccountContextProtocol) -> String {
        let hasGram = chatListHasUnreadIncomingGramTransfer(messages, readState: item.readCounters, accountPeerId: context.peerId)
        let mention = item.hasUnseenMentions && !hasGram
        guard !chatListGramBadgeHidesUnreadCounter(hasGramBadge: hasGram, unreadCount: item.readCounters?.count) else { return "" }
        if let count = item.readCounters?.count, count > 0, !mention || count > 1 {
            return "\(count)"
        } else if item.readCounters?.markedUnread == true, !mention {
            return " "
        }
        return ""
    }

    static func activityRecord(_ activities: [PeerListState.InputActivities.Activity], peerId: PeerId, colors: ColorPalette) -> Value {
        guard !activities.isEmpty,
              let display = ChatActivityPresentation.resolve((peerId, activities.map { ($0.peer.peer, $0.activity) })) else { return .null }
        let size = ChatActivityIndicatorLayer.size(for: display.animation)
        return .record([
            "text": .string(display.text),
            "color": .string(hex(colors.grayIcon)),
            "selectedColor": .string(hex(theme.chatList.activitySelectedColor)),
            "kind": .int(display.animation.rawValue),
            "width": .double(Double(size.width)),
            "height": .double(Double(size.height)),
            "top": .double(display.animation == .choosingSticker ? -1 : -4),
        ])
    }

    static func activitySignature(_ activities: [PeerListState.InputActivities.Activity]) -> String {
        guard !activities.isEmpty else { return "" }
        var hasher = Hasher()
        for activity in activities {
            hasher.combine(activity.peer.peer.id)
            hasher.combine("\(activity.activity)")
        }
        return String(UInt(bitPattern: hasher.finalize()), radix: 36)
    }

    static func outgoingState(item: EngineChatList.Item, message: Message?, draft: EngineChatList.Draft?, peer: Peer?, threadData: MessageHistoryThreadData?, context: any AccountContextProtocol) -> String {
        guard draft == nil, let message else { return "" }
        if item.hasFailed { return "icon.chatListFailed" }
        if message.flags.contains(.Unsent) { return "icon.chatListSending" }
        guard !message.flags.contains(.Incoming), message.id.peerId != context.peerId else { return "" }
        let read = threadData.map { $0.maxOutgoingReadId >= message.id.id } ?? isRead(peer: peer, message: message, readState: item.readCounters, context: context)
        return read ? "icon.chatListRead" : "icon.chatListSent"
    }

    private static func isRead(peer: Peer?, message: Message, readState: EnginePeerReadCounters?, context: any AccountContextProtocol) -> Bool {
        if let user = peer as? TelegramUser {
            if user.botInfo != nil { return !user.flags.contains(.isSupport) }
            if user.id == context.peerId { return true }
        }
        if let channel = peer as? TelegramChannel, case .broadcast = channel.info { return true }
        if let readState { return readState.isOutgoingMessageIndexRead(MessageIndex(message)) }
        return false
    }

    static func spanWeight(_ font: NSFont?) -> String {
        let traits = font?.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let weight = (traits?[.weight] as? NSNumber).map { CGFloat($0.doubleValue) } ?? NSFont.Weight.bold.rawValue
        return weight < NSFont.Weight.bold.rawValue - 0.01 ? "semibold" : "bold"
    }

    private static let defaultPreviewFont: NSFont = .normal(.text)

    static func spans(_ text: NSAttributedString, base: NSColor, staticEmoji: Bool = false) -> Value {
        let raw = text.string
        let length = raw.utf16.count
        guard length > 0 else { return .spans(.empty) }
        var string: NSString?
        var baseRGBA: UInt32?
        var plainResult: LoomParsedSpans?
        var out = ""
        var runs: [LoomRun] = []
        var location = 0
        text.enumerateAttributes(in: NSRange(location: 0, length: length)) { attributes, range, stop in
            if runs.count >= LoomSpans.maxSpans {
                stop.pointee = true
                return
            }
            let emoji = (attributes[TextInputAttributes.embedded] as? EmbeddedCustomEmojiAttributeValue)?.customEmojiAttribute
            let fullRange = range.location == 0 && range.length == length
            let piece: String
            if let emojiText = emoji?.emoji {
                piece = emojiText
            } else if fullRange {
                piece = raw
            } else {
                let ns = string ?? {
                    let s = raw as NSString
                    string = s
                    return s
                }()
                piece = ns.substring(with: range)
            }
            let n = piece.utf16.count
            guard n > 0 else { return }
            var run = LoomRun(location: location, length: n)
            if let color = attributes[.foregroundColor] as? NSColor, color !== base, color != base {
                let value = rgba(color)
                let baseValue = baseRGBA ?? {
                    let v = rgba(base)
                    baseRGBA = v
                    return v
                }()
                if value != baseValue { run.color = .rgba(value) }
            }
            let stars = (emoji?.file?.resource as? LocalBundleResource)?.name == XTR_ICON
            if let emoji, !stars { run.emoji = String(emoji.fileId) + (staticEmoji ? ":still" : "") }
            if let font = attributes[.font] as? NSFont, font !== defaultPreviewFont {
                let traits = font.fontDescriptor.symbolicTraits
                if traits.contains(.italic) { run.italic = true }
                if traits.contains(.bold) { run.weight = spanWeight(font) }
                if font.isFixedPitch { run.mono = true }
            }
            if (attributes[.strikethroughStyle] as? NSNumber)?.boolValue == true { run.strike = true }
            if attributes[TextInputAttributes.spoiler] != nil { run.spoiler = true }
            if fullRange && run.isPlain {
                plainResult = LoomParsedSpans(plain: piece)
                return
            }
            if location == 0 { out = piece } else { out += piece }
            location += n
            runs.append(run)
        }
        if let plainResult { return .spans(plainResult) }
        return runs.isEmpty ? .spans(.empty) : .spans(LoomParsedSpans(LoomRichText(string: out, runs: runs)))
    }

    static func hex(_ color: NSColor) -> String {
        let v = rgba(color)
        let d = hexDigits
        let r = Int((v >> 24) & 0xff), g = Int((v >> 16) & 0xff), b = Int((v >> 8) & 0xff), a = Int(v & 0xff)
        if a == 255 {
            return String(decoding: [0x23, d[r >> 4], d[r & 15], d[g >> 4], d[g & 15], d[b >> 4], d[b & 15]], as: UTF8.self)
        }
        return String(decoding: [0x23, d[r >> 4], d[r & 15], d[g >> 4], d[g & 15], d[b >> 4], d[b & 15], d[a >> 4], d[a & 15]], as: UTF8.self)
    }

}
