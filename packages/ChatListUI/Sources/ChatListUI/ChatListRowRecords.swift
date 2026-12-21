import Cocoa
import LoomAppKit; import ColorEquality
import ColorPalette
import Postbox
import TelegramCore
import SwiftSignalKit
import ObjcUtils
import TelegramContext
import Localization
import InlineStickerLayer
import TelegramTheme
import TelegramUtils
import ChatModeTypes
import InputDataUI
import TelegramMediaResources
import LoomCore
import LoomTelegramAPI
import LoomUI
import InAppSettings
import TelegramMediaImages
import TelegramMedia

import ChatHistoryModel

enum ChatListLoomRows {
    static func key(_ id: UIChatListEntryId) -> String {
        switch id {
        case let .chatId(itemId, peerId, index):
            switch itemId {
            case let .chatList(chatId):
                let peer = String(peerId.toInt64())
                let chat = chatId == peerId ? peer : String(chatId.toInt64())
                return "cp\(chat).\(peer).\(index)"
            case let .forum(threadId):
                return "ct\(threadId).\(peerId.toInt64()).\(index)"
            }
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
        guard case var .record(fields) = record,
              case let .record(patch) = rowPresentation.with({ $0.decide("syntheticRow", synthetic.title.map(Value.string) ?? .null, .bool(synthetic.pinned), .bool(synthetic.card)) }) else { return record }
        for (key, value) in patch { fields[key] = value.isNull ? nil : value }
        return .record(fields)
    }

    private static let topicFiles = Atomic(value: LoomPreviewMedia<TelegramMediaFile>())

    static func topicFile(for id: String) -> TelegramMediaFile? {
        topicFiles.with { $0[id] }
    }

    private static let communityDropdownCache = Atomic<(key: String, image: CGImage)?>(value: nil)

    static func communityDropdownKey(_ palette: ColorPalette, scale: CGFloat = System.backingScale) -> String {
        "\(palette.name)|\(palette.isDark)|\(scale)"
    }

    static func communityDropdownImage(palette: ColorPalette, scale: CGFloat = System.backingScale) -> CGImage {
        let key = communityDropdownKey(palette, scale: scale)
        if let cached = communityDropdownCache.with({ $0 }), cached.key == key {
            return cached.image
        }
        let image = TelegramThemeHooks.shared.image(.iconCommunityAvatarDropdown).precomposed(scale: scale)
        _ = communityDropdownCache.swap((key, image))
        return image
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

    static func bundledTopicEmojiID(_ file: TelegramMediaFile, resourceId: String? = nil) -> String {
        let id = "topic." + (resourceId ?? file.resource.id.stringRepresentation)
        topicFiles.with { $0.register(file, id: id) }
        return id
    }

    private static func topicEmojiID(_ topic: EngineChatList.ForumTopicData, message: Message, avatarDecrease: Int, cache: TopicPreviewCache?) -> String? {
        if let threadPeer = topic.threadPeer {
            return avatarEmojiPrefix + "\(avatarDecrease).\(threadPeer.id.toInt64())"
        }
        if let fileId = topic.iconFileId {
            let file = message.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
            if (file?.resource as? LocalBundleResource)?.name == XTR_ICON { return nil }
            if let file, file.mimeType.hasPrefix("bundle/") { return bundledTopicEmojiID(file) }
            return String(fileId)
        }
        if topic.id == 1 {
            return bundledTopicEmojiID(ForumUI.makeIconFile(title: topic.title, iconColor: topic.iconColor, isGeneral: true))
        }
        let icon = cache?.letterIcon(title: topic.title, color: topic.iconColor) ?? ForumUI.makeLetterIconFile(title: topic.title, iconColor: topic.iconColor)
        return bundledTopicEmojiID(icon.file, resourceId: icon.resourceId)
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

    static func topicTitleFrame(_ title: String, font: FontSpec, width: CGFloat) -> CGRect {
        LoomTextMetrics.lineFrames(title + "\n", font: font, width: width, lineLimit: 2).first ?? .zero
    }

    final class TopicPreviewCache {
        private struct IconKey: Hashable {
            let initial: [UInt8]
            let color: Int32
        }

        private var icons: [IconKey: (file: TelegramMediaFile, resourceId: String)] = [:]
        var titles = TopicTitleLayout()

        func letterIcon(title: String, color: Int32) -> (file: TelegramMediaFile, resourceId: String) {
            let initial: String = title.prefix(1)
            guard initial.utf8.count <= 64 else { return ForumUI.makeLetterIconFile(title: title, iconColor: color) }
            let key = IconKey(initial: Array(initial.utf8), color: color)
            if let icon = icons[key] { return icon }
            let icon = ForumUI.makeLetterIconFile(title: initial, iconColor: color)
            if icons.count < 64 { icons[key] = icon }
            return icon
        }
    }

    struct TopicTitleLayout {
        private var metrics = LoomPreviewMetrics()

        static func measure(_ title: String, _ font: FontSpec) -> CGFloat {
            LoomTextMetrics.containerSize(title, font: font).width
        }

        mutating func frame(_ title: String, font: FontSpec, width: CGFloat) -> CGRect {
            metrics.frame(title, font: font, revision: LoomTextMetrics.fontsRevision, width: width) {
                topicTitleFrame(title, font: font, width: width)
            }
        }

        mutating func width(_ title: String, font: FontSpec) -> CGFloat {
            metrics.frame(title, font: font, revision: LoomTextMetrics.fontsRevision) {
                CGRect(origin: .zero, size: LoomTextMetrics.containerSize(title, font: font))
            }.width
        }
    }

    struct TopicPreview {
        let chips: Value
        let active: Value
        let block: Bool
        let selectedTruncation: Bool
        let top: Double
        let width: Double
        var blockPlate: Value?
        var more: (chips: Value, active: Value, width: Double, x: Double, y: Double)?

        private static let insertion = chatRecordShape.keys.prefix { $0 < "chips" }.count
        private static let keys = chatRecordShape.keys + ["chips", "chipsActive", "chipsBlock", "chipsSelectedTruncation", "chipsTop", "chipsWidth"]
        private static let moreKeys = ["chipsMore", "chipsMoreActive", "chipsMoreWidth", "chipsMoreX", "chipsMoreY"]
        private static let plain = LoomShape.of(keys)
        private static let image = LoomShape.of(keys + ["chipsBlockPlate"])
        private static let extended = LoomShape.of(keys + moreKeys)
        private static let extendedImage = LoomShape.of(keys + ["chipsBlockPlate"] + moreKeys)

        func applying(to row: LoomRecord) -> LoomRecord {
            precondition(row.shape === chatRecordShape)
            let shape: LoomShape
            if more == nil {
                shape = blockPlate == nil ? Self.plain : Self.image
            } else {
                shape = blockPlate == nil ? Self.extended : Self.extendedImage
            }
            var values: [Value] = []
            values.reserveCapacity(shape.count)
            values.append(contentsOf: row.values[..<Self.insertion])
            values.append(chips)
            values.append(active)
            values.append(.bool(block))
            if let blockPlate { values.append(blockPlate) }
            if let more {
                values.append(more.chips)
                values.append(more.active)
                values.append(.double(more.width))
                values.append(.double(more.x))
                values.append(.double(more.y))
            }
            values.append(.bool(selectedTruncation))
            values.append(.double(top))
            values.append(.double(width))
            values.append(contentsOf: row.values[Self.insertion...])
            return LoomRecord(shape: shape, values: values)
        }
    }

    private static func topicPreview(message: Message, first: EngineChatList.ForumTopicData, remaining: ArraySlice<EngineChatList.ForumTopicData>, draft: EngineChatList.Draft?, width: CGFloat, context: any AccountContextProtocol, cache: TopicPreviewCache?) -> TopicPreview {
        let colors = theme.colors
        let font = previewFont
        let displaysAsTabs = message.peers[message.id.peerId]?.displayForumAsTabs(splitState: context.layout)
        let fastTrack = isFastTrack(first, displaysAsTabs: displaysAsTabs)
        let primary = ColorRef.rgba(rgba(colors.text))
        let title = clown + " " + first.effectiveTitle
        let titleWidth = cache?.titles.width(title, font: font) ?? TopicTitleLayout.measure(title, font)
        let limit = max(0, Int((width - 10) / (titleWidth / CGFloat(title.utf16.count)) - 3))
        let shortened = title.prefixWithDots(limit)
        let hasIcon = shortened.hasPrefix(clown)
        let titleText = (hasIcon && first.threadPeer != nil ? " " : "") + (hasIcon ? String(shortened.dropFirst()) : shortened)

        var main = LoomInlinePreview()
        if hasIcon, let emoji = topicEmojiID(first, message: message, avatarDecrease: 0, cache: cache) {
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
        let text = chatListPreviewText(account: context.account, for: message, draft: draft, isPremium: context.isPremium)
        let preview = topicPreviewText(ChatListLockdownPreview.text(text, message: message, draft: draft))
        if case let .spans(spans) = previewSpans(preview) { main.append(spans, emojiPrefix: fastTrack ? ShiftedTopicInlineMedia.prefix : nil) }

        let textWidth = max(1, width - 20)
        var result = TopicPreview(chips: main.value(), active: main.value(selected: true), block: fastTrack,
                                  selectedTruncation: displaysAsTabs == true || first.threadPeer != nil,
                                  top: Double(LoomTextMetrics.singleLineHeight(FontSpec(size: 14, weight: "medium")) - 16), width: Double(textWidth))
        guard fastTrack || !remaining.isEmpty else { return result }
        let heading = (hasIcon ? clown : "") + titleText
        let firstLine: CGRect
        if fastTrack {
            let frames = LoomTextMetrics.lineFrames(LoomRichText(string: main.string, runs: main.runs), font: font, width: textWidth, lineLimit: 2)
            firstLine = frames.first ?? .zero
            if let lastLine = frames.last {
                let rects = ChatListTopicBlock.rects(for: frames)
                let blockWidth = rects.map(\.width).max() ?? 0
                let top = Int(rects.first?.minY ?? 0)
                result.blockPlate = .record([
                    "lines": .list(rects.map { .list([.int(Int($0.minY) - top), .int(Int($0.width)), .int(Int($0.height))]) }),
                    "width": .double(blockWidth), "height": .double(lastLine.maxY - firstLine.minY + 5),
                    "hitHeight": .double(lastLine.maxY + 2), "label": .string((titleText + "\n" + authorPrefix + preview.text).replacingOccurrences(of: clown, with: "").trimmingCharacters(in: .whitespacesAndNewlines))
                ])
            }
        } else {
            firstLine = cache?.titles.frame(heading, font: font, width: textWidth) ?? topicTitleFrame(heading, font: font, width: textWidth)
        }

        if !remaining.isEmpty, width - firstLine.width > 40 {
            var more = LoomInlinePreview()
            let chipMark = LoomView.interfaceRightToLeft ? "\u{200F}" : ""
            more.append(chipMark)
            for topic in remaining {
                if let emoji = topicEmojiID(topic, message: message, avatarDecrease: 5, cache: cache) { more.append(clown, emoji: emoji) }
                more.append(topic.effectiveTitle, color: topic.isUnread ? primary : nil)
                more.append(chipMark + " ", color: .rgba(0x000000ff))
            }
            result.more = (more.value(), more.value(selected: true), Double(width - 15 - firstLine.width),
                           Double(firstLine.maxX + 6), Double(firstLine.minY - firstLine.height + 2))
        }
        return result
    }

    static let avatarEmojiPrefix = "avatar."
    static let signatureAvatarPrefix = "signature."

    static func senderAvatar(_ author: Peer, importedSignature: String? = nil) -> String {
        avatarEmojiPrefix + (importedSignature.map { signatureAvatarPrefix + $0 } ?? String(author.id.toInt64()))
    }

    static func chatType(_ peer: Peer) -> String {
        if peer is TelegramUser { return "private" }
        return peer.isChannel ? "broadcast" : "group"
    }

    static let previewFont = FontSpec(size: 13, weight: "regular")
    static let badgeFont = FontSpec(size: 11, weight: "medium")

    static func legacyBadgeWidth(_ text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let lineHeight = LoomTextMetrics.lineHeight(badgeFont)
        return max(lineHeight + floor(lineHeight * 0.12) + 7, ceil(LoomTextMetrics.width(text, font: badgeFont, trailingWhitespace: false)) + 8)
    }

    private static func statusReserve(_ peer: Peer, accountPeerId: PeerId) -> CGFloat {
        guard peer.id != accountPeerId else { return 0 }
        return [false, true].reduce(0) { reserved, left in
            reserved + (PremiumStatusControl.controlSize(peer, false, left: left).map { $0.width + 4 } ?? 0)
        }
    }

    static func appendRowPeers(_ item: EngineChatList.Item, to peers: inout [Peer], includeAuthors: Bool = true) {
        if let peer = item.renderedPeer.chatMainPeer?._asPeer() {
            if peers.last !== peer { peers.append(peer) }
            if peer.isMonoForum, let main = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer(), main.id != peer.id {
                peers.append(main)
            }
        }
        guard includeAuthors else { return }
        for topic in item.topForumTopicItems {
            if let peer = topic.threadPeer?._asPeer(), peers.last !== peer { peers.append(peer) }
        }
        if let message = item.messages.first?._asMessage(), let sender = ChatListMessageSender.resolve(message),
           sender.importedSignature == nil, peers.last !== sender.peer {
            peers.append(sender.peer)
        }
    }

    static func isAd(_ entry: UIChatListEntry) -> Bool {
        if case let .chat(_, _, addition, _, _, _, _, _, _, _, _, _) = entry { return addition != nil }
        return false
    }

    private struct TagKey: Equatable {
        let title: String, entities: [MessageTextEntity], color: Int, single: Bool, animated: Bool, fonts: Int
        #if DEBUG
        var generation = ChatListShell.generation
        #endif
    }

    private static let tags = Atomic(value: LoomMediaCache<Int32, (TagKey, Value)>(capacity: 256))
    private static let folderTagOverflowColor = 7

    private static let rowTokens = Atomic<(palette: ColorPalette, tokens: [String: CGColor])?>(value: nil)

    static func applyRowTheme(_ theme: inout LoomTheme, presentation: TelegramPresentationTheme) {
        theme.nativeFonts["chatListFolderTag"] = presentation.fonts.bold(10)
        let palette = presentation.colors
        if let cached = rowTokens.with({ $0?.palette === palette ? $0?.tokens : nil }) {
            theme.colors.merge(cached) { _, token in token }
            return
        }
        var tokens: [String: CGColor] = [:]
        for (tone, fill, ink) in [
            ("constructive", palette.revealAction_constructive_background, palette.revealAction_constructive_foreground),
            ("destructive", palette.revealAction_destructive_background, palette.revealAction_destructive_foreground),
            ("inactive", palette.revealAction_inactive_background, palette.revealAction_inactive_foreground),
            ("quiet", palette.revealAction_inactive_background, palette.revealAction_neutral1_foreground),
            ("neutral", palette.revealAction_neutral2_background, palette.revealAction_neutral2_foreground),
            ("accent", palette.revealAction_accent_background, palette.revealAction_accent_foreground)
        ] {
            tokens["chatListSwipeFill." + tone] = fill.cgColor
            tokens["chatListSwipeInk." + tone] = ink.cgColor
        }
        for index in 0...folderTagOverflowColor {
            let accent = folderTagAccent(index, palette: palette)
            tokens[folderTagFill(index)] = palette.parent.isMonochrome ? palette.grayForeground.cgColor : accent.copy(alpha: 0.1) ?? accent
            tokens[folderTagInk(index)] = palette.parent.isMonochrome ? palette.text.cgColor : accent
        }
        _ = rowTokens.swap((palette, tokens))
        theme.colors.merge(tokens) { _, token in token }
    }

    private static func folderTagAccent(_ index: Int, palette: ColorPalette) -> CGColor {
        (index == folderTagOverflowColor ? palette.grayIcon : palette.peerColors(index).bottom).cgColor
    }

    private static func folderTagFill(_ index: Int) -> String { "chatListFolderTagFill.\(index)" }

    private static func folderTagInk(_ index: Int) -> String { "chatListFolderTagInk.\(index)" }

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
        let single = context.layout == .single
        let revision = LoomTextMetrics.fontsRevision
        func record(_ id: Int32, _ title: String, _ entities: [MessageTextEntity], _ color: Int, _ animated: Bool) -> Value {
            let key = TagKey(title: title, entities: entities, color: color, single: single, animated: animated, fonts: revision)
            if let cached = tags.with({ $0.peek(id) }), cached.0 == key { return cached.1 }
            let marks: [Value] = entities.compactMap { entity in
                guard case let .CustomEmoji(_, id) = entity.type, !entity.range.isEmpty else { return nil }
                return ["offset": .int(entity.range.lowerBound), "length": .int(entity.range.count), "emoji": .string(String(id))]
            }
            let value = rowPresentation.with { $0.decide("folderTag", .string(title), .list(marks), .int(color), .bool(single), .bool(animated)) }
            tags.with { _ = $0.store((key, value), for: id) }
            return value
        }
        let items = folders.compactMap { tab -> Value? in
            guard let color = tab.data?.color else { return nil }
            return record(tab.id, tab.title, tab.entities, abs(Int(color.rawValue) % folderTagOverflowColor), tab.enableAnimations)
        }
        return (items, ["availableWidth": .double(Double(availableWidth)), "overflow": record(.min, "", [], folderTagOverflowColor, true)])
    }

    private static func tagCaptionWidth(_ title: String, font: FontSpec, width: CGFloat) -> CGFloat {
        LoomTextMetrics.hostSize(title, font: font, maxWidth: max(1, width), lineLimit: 1).width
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

    static func peerKind(_ peer: Peer, topic: Bool, forum: Bool) -> String {
        if topic { return "topic" }
        if peer.isMonoForum { return "monoforum" }
        if forum { return "forum" }
        if let channel = peer as? TelegramChannel {
            if case .broadcast = channel.info { return "channel" }
            return "group"
        }
        if peer is TelegramGroup { return "group" }
        if peer.botInfo != nil { return "bot" }
        return "user"
    }

    static let chatRecordShape = LoomShape.of(sorted: [
        "activity", "archived", "assistant", "avatar", "badge", "badgeMuted", "call", "canDrop", "canMove",
        "canPreview", "chatType", "closed", "closedTopic", "community", "compact", "date", "dateContext", "failed", "forum", "forumOpen", "forumSelected", "gram",
        "hidden", "id", "inset", "kind", "mediaPreviews", "mention", "miniApp",
        "miniAppButton", "miniAppTextWidth", "monoforum", "muted", "myNotes", "next", "online", "outgoingRead", "peerId", "peerKind", "peerStatus", "pinned", "poll",
        "reaction", "secret", "senderAvatar", "senderName", "senderPost", "sending", "short", "stack", "star", "statusReserve",
        "story", "storyReply", "swipe", "tagLayout", "tags", "text", "timer", "title", "titleColor",
        "topic", "topicForward", "topicIcon", "topicSender", "topicYMD", "topics", "typing",
    ])

    private static let archiveRecordShape = LoomShape.of(sorted: [
        "animate", "archiveHidden", "avatar", "badgeMuted", "call", "collapsed", "community", "compact", "date", "height",
        "hidden", "id", "kind", "live", "liveTop", "next", "online", "peerId", "peers", "stack", "star", "stories", "storyCount",
        "swipe", "text", "timer", "topicIcon", "unreadCount",
    ])

    static let stubRecordShape = LoomShape.of(sorted: ["height", "id", "kind"])
    static let spaceRecordShape = LoomShape.of(sorted: ["id", "kind"])

    private enum PreviewAdjustment {
        case none, trim, prefixAndTrim
    }

    private static func unicodePreviewAdjustment(_ text: String) -> PreviewAdjustment {
        var needsTrim = false
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .enclosingMark: return .prefixAndTrim
            case .spacingMark: needsTrim = true
            default:
                if scalar == "\u{2028}" || scalar == "\u{fffc}" { needsTrim = true }
            }
        }
        guard !needsTrim, let first = text.unicodeScalars.first, !CharacterSet.whitespacesAndNewlines.contains(first),
              let last = text.last, !last.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains) else { return .trim }
        return .none
    }

    static func directPreview(_ message: Message) -> Value? {
        guard message.media.isEmpty, message.attributes.count <= 1, !message.text.isEmpty,
              message.id.peerId != servicePeerId, message.id.peerId != verifyCodePeerId else { return nil }
        let attribute = message.attributes.first as? TextEntitiesMessageAttribute
        guard message.attributes.isEmpty || attribute != nil else { return nil }
        let text = message.text
        let length = text.utf16.count
        guard length <= previewCharacterLimit, !text.utf8.contains(10) else { return nil }
        if text.utf8.count == length {
            guard let first = text.utf8.first, first > 32, let last = text.utf8.last, last > 32 else { return nil }
        } else if unicodePreviewAdjustment(text) != .none {
            return nil
        }
        guard let attribute else { return .spans(LoomParsedSpans(plain: text)) }
        guard !LockdownContentPolicy.restricts(message) else { return nil }
        return LoomInlinePreview.line(text, entities: attribute.entities) { entity in
            guard case let .CustomEmoji(_, fileId) = entity.type else { return nil }
            let file = message.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
            return file?.resource is LocalBundleResource ? nil : (entity.range, fileId)
        }
    }

    static func topicPreviewText(_ text: ChatListPreviewText) -> ChatListPreviewText {
        let length = text.length
        if length <= previewCharacterLimit {
            let string = text.text
            if string.utf8.count == length || unicodePreviewAdjustment(string) != .prefixAndTrim {
                return text
            }
        }
        return text.previewPrefix(lines: 2)
    }

    private static let previewCharacterLimit = 2 * ChatListPreviewText.previewCharactersPerLine
    private static let rowPresentation = Atomic(value: ChatListShell())

    static func draftCaption(_ draft: EngineChatList.Draft) -> Value? {
        let limit = previewCharacterLimit
        guard !draft.text.isEmpty, draft.text.utf16.count <= limit else { return nil }
        let label = translate(key: "ChatList.Draft", [])
        var body = ChatListPreviewText(draft.text)
        if !draft.entities.isEmpty { body.embedEmoji(draft.entities, associatedMedia: [:], ignoreSpoiler: true) }
        let model: Value = ["preview": body.loomModel(), "length": .int(body.length),
                            "nativeText": .bool(needsNativeDraftText(label) || needsNativeDraftText(body.text))]
        let result = rowPresentation.with { $0.decide("draftCaption", .string(label), model, .int(limit), .string("red"), .null) }
        return result.isNull ? nil : .spans(LoomParsedSpans(LoomSpans.parse(result)))
    }

    private static func needsNativeDraftText(_ text: String) -> Bool {
        guard text.utf8.count != text.utf16.count else { return false }
        return text.unicodeScalars.contains { scalar in
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .enclosingMark, .spacingMark: return true
            default: return scalar == "\u{2028}" || scalar == "\u{fffc}" || scalar == "\u{200d}" || scalar.properties.isEmojiModifier
            }
        }
    }

    static func withoutServiceInk(_ preview: Value) -> Value? {
        guard case let .spans(parsed) = preview else { return nil }
        let rich = parsed.rich
        let service = ColorRef.token(chatListServiceInk)
        guard rich.runs.contains(where: { $0.color == service }) else { return nil }
        let runs = rich.runs.map { run -> LoomRun in
            var run = run
            if run.color == service { run.color = nil }
            return run
        }
        return .spans(LoomParsedSpans(LoomRichText(string: rich.string, runs: runs)))
    }

    static func previewText(_ text: ChatListPreviewText) -> ChatListPreviewText {
        let length = text.length
        guard length <= previewCharacterLimit else {
            return text.previewPrefix(lines: 2).trimmed()
        }
        let string = text.text
        if string.utf8.count == length {
            if let first = string.utf8.first, first > 32, let last = string.utf8.last, last > 32 {
                return text
            }
        } else {
            switch unicodePreviewAdjustment(string) {
            case .none: return text
            case .prefixAndTrim: return text.previewPrefix(lines: 2).trimmed()
            case .trim: break
            }
        }
        return text.trimmed()
    }

    static func previewSpans(_ preview: ChatListPreviewText, still: Bool = false) -> Value {
        guard !preview.isEmpty else { return .spans(.empty) }
        if preview.marks.isEmpty { return .spans(LoomParsedSpans(plain: preview.text)) }
        let result = rowPresentation.with { $0.decide("previewSpans", preview.loomModel(), .bool(still)) }
        return result.isNull ? .spans(.empty) : .spans(LoomParsedSpans(LoomSpans.parse(result)))
    }

    static func previewMarkWidth(mentionOrGram: Bool, reaction: Bool, poll: Bool, assistantReply: Bool) -> CGFloat {
        let count = (mentionOrGram ? 1 : 0) + (reaction ? 1 : 0) + (poll ? 1 : 0) + (assistantReply ? 1 : 0)
        return CGFloat(count * 24)
    }

    static func record(_ entry: UIChatListEntry, key: String, next: String = "", groupId: EngineChatList.Group, savedMessages: Bool = false, context: any AccountContextProtocol, width: CGFloat = 0, dates: DateCache? = nil, topicsOverride: Bool? = nil,
                       previousFolderTagTopicWidth: CGFloat = 0, topicCache: @autoclosure () -> TopicPreviewCache? = nil,
                       activityCache: @autoclosure () -> ActivityCache? = nil, ignoresDraft: Bool = false) -> Value? {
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
        let isForum = peerIsChannelForum(peer)
        let story: Value = item.storyStats.map { stats in
            .record([
                "total": .int(Int(stats.totalCount)), "unseen": .int(Int(stats.unseenCount)),
                "closeFriends": .bool(stats.hasUnseenCloseFriends), "live": .bool(stats.hasLiveItems),
                "own": .bool(peer.id == context.peerId), "forum": .bool(isForum),
                "badgeHeight": .double(stats.hasLiveItems ? Double(liveBadgeHeight) : 0)
            ])
        } ?? .null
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
            avatar = ChatListLoomRows.myNotesAvatar
        } else if peer.id.isAnonymousSavedMessages {
            title = .string(peer.displayTitle)
            avatar = ChatListLoomRows.hiddenAuthorAvatar
        } else if peer.id == context.peerId {
            title = .null
            myNotes = .bool(false)
            avatar = ChatListLoomRows.savedAvatar
        } else if peer.id == repliesPeerId {
            title = .string(peer.displayTitle)
            avatar = ChatListLoomRows.repliesAvatar
        } else if peer.isMonoForum, let main = renderedPeer.chatOrMonoforumMainPeer?._asPeer() {
            title = .string(main.displayTitle)
            avatar = LoomPeerAvatars.name(peer.id)
        } else {
            title = .string(peer.displayTitle)
            avatar = LoomPeerAvatars.name(peer.id)
        }
        let timer: Value = item.autoremoveTimeout.map { .record(["seconds": .int(Int($0))]) } ?? .string("")

        var topicYMD: Value = .null
        var date = ""
        if let message {
            let timestamp = Int32(clamping: Int64(TimeInterval(message.timestamp) - context.timeDifference))
            if isTopic {
                var instant = time_t(timestamp), local = tm()
                localtime_r(&instant, &local)
                topicYMD = .list([.int(Int(local.tm_year) + 1900), .int(Int(local.tm_mon) + 1), .int(Int(local.tm_mday))])
            }
            date = dates?.format(timestamp) ?? DateUtils.string(forMessageListDate: timestamp)
        }

        let closedTopic = thread?.data.isClosed == true
        let closed = draft == nil && message != nil && closedTopic
        let failed = item.hasFailed && message != nil
        let sending = message?.flags.contains(.Unsent) == true

        let hasGram = chatListHasUnreadIncomingGramTransfer(messages, readState: item.readCounters, accountPeerId: context.peerId)
        let mention = item.hasUnseenMentions && !hasGram
        let reaction = item.hasUnseenReactions && !hasGram
        let poll = item.hasUnseenPollVotes && !hasGram
        let badge = badgeText(item.readCounters, mention: item.hasUnseenMentions, hasGram: hasGram)
        let miniApp = !isTopic && peer.botInfo?.flags.contains(.hasWebApp) == true && (item.readCounters?.count ?? 0) == 0 && !hasGram && context.layout != .minimisize
        let miniAppCaption = miniApp ? ChatListMiniAppCaption() : nil
        let miniAppWidth = miniAppCaption?.size.width ?? 0
        let pinned = addition == nil && entry.index.pinningIndex != nil
        let inset: CGFloat = isTopic ? (appearMode == .short ? 35 : 50) : 70
        let folderTags = isTopic ? [] : matchingFolderTags(entry, peer: peer, context: context)
        let topics = topicsOverride != false && message != nil && !item.topForumTopicItems.isEmpty && !hideContent && context.layout != .minimisize && folderTags.isEmpty
        let opensForum = isForum && !isTopic && !peer.displayForumAsTabs(splitState: context.layout)
        let storyReply = messages.contains(where: { $0.storyAttribute != nil })
        let mediaPreviews: [Value]
        if draft == nil, !isSecret, item.topForumTopicItems.isEmpty {
            mediaPreviews = chatListPreviewMedia(messages, size: previewMediaSize, limit: previewMediaLimit).enumerated().map { index, preview in
                let video = preview.media as? TelegramMediaFile
                return .record([
                    "image": .string(previewMediaName(row: key, index: index, message: preview.message, media: preview.media)),
                    "videoLayout": video?.videoMessageLayout.map { .list([.int(Int($0.shape.rawValue)), .double(Double($0.aspect))]) } ?? .null,
                    "play": .bool(video.map { !$0.isAnimated && !$0.isInstantVideo } ?? false),
                    "protected": .bool(preview.message.containsSecretMedia || preview.message.isCopyProtected() || preview.message.paidContent != nil),
                    "spoiler": .bool(preview.message.isMediaSpoilered),
                ])
            }
        } else { mediaPreviews = [] }
        let chatType = ChatListLoomRows.chatType(peer)
        var topicSender: Value = .null
        var senderName = ""
        var senderAvatar = ""
        var senderPost = false
        var topic = ""
        if !topics, let message, draft == nil, let sender = ChatListMessageSender.author(of: message) {
            let author = sender.peer
            let mine = author.id == context.account.peerId
            var name = mine ? L.chatList.you : author.displayTitle
            if chatType == "group", let data = item.forumTopicData, isForum {
                topic = data.title
            } else if chatType == "group", peer.isCommunity, let child = message.peers[message.id.peerId], child.id != peer.id {
                name = author.compactDisplayTitle
                topic = child.displayTitle
            }
            if isTopic && !mine { topicSender = .string(author.compactDisplayTitle) }
            senderName = name
            senderAvatar = mine ? "" : ChatListLoomRows.senderAvatar(author, importedSignature: sender.importedSignature)
            senderPost = message.peers[message.id.peerId]?.isChannel == true
        }
        let inlineAvatar = !senderAvatar.isEmpty && !isTopic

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
        let preview: Value
        if topics {
            preview = .spans(.empty)
        } else if addition != nil, message == nil {
            preview = previewSpans(previewText(ChatListPreviewText(adText ?? "")))
        } else if let draft, let caption = draftCaption(draft) {
            preview = caption
        } else if draft == nil, !isSecret, let message, let direct = directPreview(message), theme.chatList.grayTextColor == colors.grayText {
            preview = direct
        } else {
            let text = chatListPreviewText(account: context.account, for: message, messagesCount: messages.count, renderedPeer: renderedPeer, draft: draft, isPremium: context.isPremium)
            preview = previewSpans(previewText(ChatListLockdownPreview.text(text, message: message, draft: draft)))
        }

        let channel = peer as? TelegramChannel
        let community = !isTopic && channel?.linkedCommunityId != nil

        var online = false
        if let presence = item.presence?._asPresence(), context.peerId != renderedPeer.peerId, renderedPeer.peerId != servicePeerId {
            let timestamp = CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970
            if case .online = relativeUserPresenceStatus(presence, timeDifference: context.timeDifference, relativeTo: Int32(clamping: Int64(timestamp))) {
                online = true
            }
        }

        let peerStatus = peerStatusRecord(peer, accountPeerId: context.peerId)

        let muted = item.isMuted
        let monoforumCaption = peer.isMonoForum ? ChatListMonoForumCaption() : nil
        let titlePeer = renderedPeer.chatOrMonoforumMainPeer?._asPeer() ?? peer
        let stateIsRead = message.map { message in
            thread.map { $0.data.maxOutgoingReadId >= message.id.id } ?? isRead(peer: peer, message: message, readState: item.readCounters, context: context)
        } ?? false
        let outgoing = message.map { !$0.flags.contains(.Incoming) && $0.id.peerId != context.peerId } ?? false
        let outgoingRead: Value = outgoing ? .bool(stateIsRead) : .null
        let swipes: Value = savedMessages ? .null : entry.revealData(groupId, context: context)
        let tags: (items: [Value], layout: Value)
        var folderTagTopicWidth: CGFloat = 0
        if folderTags.isEmpty {
            tags = ([], .null)
        } else {
            var tagWidthBudget = max(200, width) - 27 - (inset - 20)
            let badgeWidth = legacyBadgeWidth(badge)
            if badgeWidth > 0 { tagWidthBudget -= badgeWidth + 5 }
            tagWidthBudget -= previewMarkWidth(mentionOrGram: mention || hasGram, reaction: reaction, poll: poll, assistantReply: assistantReply)
            if let message, !message.flags.contains(.Incoming), message.id.peerId != context.peerId {
                let forumRead = isForum && (item.topForumTopicItems.first.map { $0.maxOutgoingReadMessageId <= message.id } ?? false)
                tagWidthBudget -= stateIsRead || forumRead ? 20 : 12
            }
            if draft == nil, !mediaPreviews.isEmpty {
                tagWidthBudget -= CGFloat(mediaPreviews.count) * 16 + 40
            }
            if !topic.isEmpty {
                let captionBudget = tagWidthBudget - 45 - previousFolderTagTopicWidth
                let font = previewFont
                let sender = (inlineAvatar ? clown + " " : "") + senderName
                let senderWidth = tagCaptionWidth(sender, font: font, width: captionBudget / 2 - 20)
                folderTagTopicWidth = tagCaptionWidth(topic, font: font, width: captionBudget - senderWidth - 20)
                tagWidthBudget -= folderTagTopicWidth + 45
            }
            tags = tagRecords(folderTags, availableWidth: tagWidthBudget, context: context)
        }

        let visibleActivities = item.topForumTopicItems.isEmpty ? activities : []
        let activity = activityRecord(visibleActivities, peerId: renderedPeer.peerId, cache: activityCache())

        var fields = LoomRecord(shape: chatRecordShape, values: [
            activity.record,
            .bool(groupId != .root),
            .bool(assistantReply),
            .string(avatar),
            .string(badge),
            .bool(item.readCounters?.isMuted == true),
            .bool(channel?.flags.contains(.hasActiveVoiceChat) == true),
            .bool(peer.canSendMessage(false, threadData: thread?.data)),
            .bool(!isTopic || channel?.hasPermission(.pinMessages) == true),
            .bool(canPreview),
            .string(chatType),
            .bool(closed),
            .bool(closedTopic),
            .bool(community),
            .bool(context.layout == .minimisize || hideContent),
            .string(date),
            dateContext,
            .bool(failed),
            .bool(opensForum),
            .bool(isForum && !isTopic && selectedForum == peer.id),
            .bool(selectedForum != nil),
            .bool(hasGram),
            .bool(hideContent),
            .string(key),
            .double(Double(inset)),
            .string("chat"),
            .list(mediaPreviews),
            .bool(mention),
            .bool(miniApp),
            miniAppCaption?.button(rowHeight: 70, margin: 9, pinned: pinned) ?? .null,
            .double(Double(miniAppWidth)),
            monoforumCaption?.record ?? .null,
            .bool(muted),
            myNotes,
            .string(next),
            .bool(online),
            outgoingRead,
            .string(String(peer.id.toInt64())),
            .string(peerKind(peer, topic: isTopic, forum: isForum)),
            peerStatus,
            .bool(pinned),
            .bool(poll),
            .bool(reaction),
            .bool(isSecret),
            .string(senderAvatar),
            .string(senderName),
            .bool(senderPost),
            .bool(sending),
            .bool(appearMode == .short),
            .bool(peer.isCommunity),
            .bool(channel?.subscriptionUntilDate != nil),
            .double(Double(statusReserve(titlePeer, accountPeerId: context.peerId))),
            story,
            .bool(storyReply),
            swipes,
            tags.layout,
            .list(tags.items),
            preview,
            timer,
            title,
            .string(isSecret ? "accent" : "text"),
            .string(topic),
            .bool(isTopic && draft == nil && message?.forwardInfo != nil), .string(topicIcon), topicSender, topicYMD,
            .bool(topics),
            .string(activity.key),
        ])
        if topics, let message, let first = item.topForumTopicItems.first {
            var reserved = badge.isEmpty ? (pinned ? 20 : 0) : legacyBadgeWidth(badge) + 5
            reserved += previewMarkWidth(mentionOrGram: mention || hasGram, reaction: reaction, poll: poll, assistantReply: assistantReply)
            if miniApp { reserved += miniAppWidth + 28 }
            let previewWidth = max(200, width) - 27 - reserved - (inset - 20)
            let preview = topicPreview(message: message, first: first, remaining: item.topForumTopicItems.dropFirst(), draft: draft, width: previewWidth, context: context, cache: topicCache())
            fields = preview.applying(to: fields)
        }
        if folderTagTopicWidth > 0 {
            fields["folderTagTopicWidth"] = .double(Double(folderTagTopicWidth))
        }
        if let active = withoutServiceInk(preview) {
            fields["textActive"] = active
        }
        if draft != nil, !ignoresDraft,
           let plain = record(entry, key: key, groupId: groupId, savedMessages: savedMessages, context: context, width: width, dates: dates,
                              topicsOverride: topicsOverride, previousFolderTagTopicWidth: previousFolderTagTopicWidth, topicCache: topicCache(), activityCache: activityCache(), ignoresDraft: true) {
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
        let caption = item.draft.flatMap { draftCaption($0) }
        let preview = caption ?? previewSpans(previewText(ChatListLockdownPreview.text(chatListPreviewText(account: context.account, for: message, messagesCount: messages.count, renderedPeer: item.renderedPeer, draft: item.draft, isPremium: context.isPremium), message: message, draft: item.draft)))
        let badge = badgeText(item, messages: messages, context: context)
        let swipes = entry.revealData(groupId, context: context)
        return .record([
            "id": .string(key), "kind": .string("chat"), "next": .string(""), "peerId": .string(String(item.renderedPeer.peerId.toInt64())), "avatar": .string(""),
            "title": .string(""), "titleColor": .string("text"), "secret": .bool(false),
            "muted": .bool(item.isMuted), "pinned": .bool(entry.index.pinningIndex != nil), "date": .string(date),
            "dateContext": item.draft == nil ? .null : .record(["hasDraft": .bool(true)]), "failed": .bool(item.hasFailed && message != nil),
            "sending": .bool(message?.flags.contains(.Unsent) == true), "outgoingRead": outgoingRead(message, readState: item.readCounters, context: context),
            "senderName": .string(""), "text": preview, "typing": .string(""), "badge": .string(badge),
            "badgeMuted": .bool(item.isMuted || (item.readCounters?.isMuted ?? false)), "mention": .bool(item.hasUnseenMentions), "gram": .bool(false),
            "reaction": .bool(item.hasUnseenReactions), "poll": .bool(false), "assistant": .bool(false), "archived": .bool(groupId != .root), "call": .bool(false),
            "live": .bool(false), "monoforum": .null, "liveTop": .double(0), "star": .bool(false), "community": .bool(false), "timer": .string(""),
            "online": .bool(false), "compact": .bool(context.layout == .minimisize || hideContent), "ring": .string(""), "miniApp": .bool(false), "tags": .list([]),
            "canDrop": .bool(false), "storyTap": .bool(false), "topic": .string(""), "topics": .bool(false),
            "forum": .bool(false), "forumOpen": .bool(false), "topicIcon": .string(""), "closed": .bool(false), "inset": .double(70),
            "short": .bool(appearMode == .short), "canMove": .bool(true),
            "stack": .bool(false), "hidden": .bool(hideContent), "peerless": .bool(true),
            "swipe": swipes,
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

    static func archiveRecord(_ entry: UIChatListEntry, key: String, item legacyItem: ChatListRow, context: any AccountContextProtocol, dates: DateCache? = nil) -> Value? {
        guard case let .group(_, group, _, hideStatus, _, hideContent, storyState) = entry, group.id != .root else { return nil }
        guard let row = legacyItem as? ChatListRowItem else { return nil }
        if row.isAutohidden { return autohiddenRecord(key: key) }
        let stories: [Value] = storyState?.items.map {
            .record(["unseenCount": .int(Int($0.unseenCount)), "hasLiveItems": .bool($0.hasLiveItems)])
        } ?? []
        let compact = row.shouldHideContent
        var date = ""
        if let message = group.topMessage?._asMessage() {
            let timestamp = Int32(clamping: Int64(TimeInterval(message.timestamp) - context.timeDifference))
            date = dates?.format(timestamp) ?? DateUtils.string(forMessageListDate: timestamp)
        }
        var text: Value = .spans(.empty)
        var peers: [Value] = []
        if group.items.count == 1 {
            let topMessage = group.topMessage?._asMessage()
            text = previewSpans(previewText(ChatListLockdownPreview.text(chatListPreviewText(account: context.account, for: topMessage, messagesCount: 1, folder: true), message: topMessage)))
        } else {
            peers = group.items.compactMap { item in
                guard let title = item.peer.chatMainPeer?._asPeer().compactDisplayTitle else { return nil }
                return .record(["title": .string(title), "unread": .bool(item.isUnread)])
            }
        }
        let swipes: Value = row.hasRevealState && !row.isAd && !context.isFrozen && !row.usesCompactLayout
            ? ["group": true, "hideable": .bool(row.hideStatus != nil), "hidden": .bool(row.hideStatus?.isHidden == true)] : .null
        return .record(LoomRecord(shape: archiveRecordShape, values: [
            .bool(row.animateArchive),
            .bool(hideStatus.isHidden),
            .string(hideStatus.isHidden ? ChatListLoomRows.archiveHiddenAvatar : ChatListLoomRows.archiveAvatar),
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
            .list(peers),
            .bool(false),
            .bool(false),
            .list(stories),
            .int(storyState?.items.count ?? 0),
            swipes,
            text,
            .string(""),
            .string(""),
            .int(Int(group.unreadCount)),
        ]))
    }

    static let archiveLottiePrefix = "chatlist-archive:"

    static let communityStackCard = CGRect(x: 40.0 / 240.0, y: 40.0 / 240.0, width: 158.0 / 240.0, height: 158.0 / 240.0)

    static func badgeText(_ item: EngineChatList.Item, messages: @autoclosure () -> [Message], context: any AccountContextProtocol) -> String {
        badgeText(item.readCounters, mention: item.hasUnseenMentions, hasGram: chatListHasUnreadIncomingGramTransfer(messages(), readState: item.readCounters, accountPeerId: context.peerId))
    }

    static func badgeText(_ counters: EnginePeerReadCounters?, mention: Bool, hasGram: @autoclosure () -> Bool) -> String {
        guard let counters else { return "" }
        let count = counters.count
        if count > 1 { return String(count) }
        if mention { return "" }
        if count == 1 {
            return chatListGramBadgeHidesUnreadCounter(hasGramBadge: hasGram(), unreadCount: count) ? "" : "1"
        }
        return counters.markedUnread ? " " : ""
    }

    final class ActivityCache {
        private static let shape = LoomShape.of(sorted: ["kind", "text"])
        private var last: (animation: ChatActivityAnimation, text: String, record: Value, key: String)?

        func record(_ display: ChatActivityPresentation) -> (record: Value, key: String) {
            if let last, last.animation == display.animation, last.text.utf8.elementsEqual(display.text.utf8) {
                return (last.record, last.key)
            }
            let key = String(display.animation.rawValue)
            let record = Value.record(LoomRecord(shape: Self.shape, values: [.int(display.animation.rawValue), .string(display.text)]))
            last = (display.animation, display.text, record, key)
            return (record, key)
        }
    }

    static func activityRecord(_ activities: [PeerListState.InputActivities.Activity], peerId: PeerId,
                               cache: @autoclosure () -> ActivityCache? = nil) -> (record: Value, key: String) {
        guard !activities.isEmpty,
              let display = ChatActivityPresentation.resolve((peerId, activities.map { ($0.peer.peer, $0.activity) })) else { return (.null, "") }
        return (cache() ?? ActivityCache()).record(display)
    }

    private static func outgoingRead(_ message: Message?, readState: EnginePeerReadCounters?, context: any AccountContextProtocol) -> Value {
        guard let message, !message.flags.contains(.Incoming), message.id.peerId != context.peerId else { return .null }
        return .bool(isRead(peer: nil, message: message, readState: readState, context: context))
    }

    private static func peerStatusRecord(_ peer: Peer, accountPeerId: PeerId) -> Value {
        guard peer.id != accountPeerId, PremiumStatusControl.hasControl(peer, left: false) else { return .null }
        return .record([
            "emoji": .bool(peer.emojiStatus != nil), "verified": .bool(peer.isVerified), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake),
            "premium": .bool(peer.isPremium), "width": .int(peer.emojiStatus == nil ? 16 : Int(PremiumStatusControl.controlSize(peer, false, left: false)?.width ?? 16)),
        ])
    }

    private static func isRead(peer: Peer?, message: Message, readState: EnginePeerReadCounters?, context: any AccountContextProtocol) -> Bool {
        if let user = peer as? TelegramUser {
            if user.botInfo != nil { return !user.flags.contains(.isSupport) }
            if user.id == context.peerId { return true }
        }
        if let channel = peer as? TelegramChannel, case .broadcast = channel.info { return true }
        return readState?.isOutgoingMessageIndexRead(MessageIndex(message)) ?? false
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
