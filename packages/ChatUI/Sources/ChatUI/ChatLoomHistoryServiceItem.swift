import Cocoa
import ChatHistoryModel
import CoreText
import HTMLBubbles
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import InlineStickerLayer
import LocalAnimations
import TGUIKit
import Quartz.ImageKit

protocol ChatHistoryServiceRow: ChatHistoryMessageRow {
    var serviceText: ChatHostSelectableText { get }
    var serviceBlockImage: CGImage? { get }
    var shouldBlurService: Bool { get }
}

final class ChatLoomHistoryServiceItem: HostedRowItem, ChatHistoryServiceRow, ChatServiceCardRow, ChatReactionsRow {
    private static let preparationQueue = DispatchQueue(label: "chat.history.service.text", qos: .userInitiated)

    private struct PreparedText {
        let layout: LoomHostTextLayout
        let block: CGImage?
        let blursBlock: Bool
    }

    let entry: ChatHistoryEntry
    let chatInteraction: ChatInteraction
    let presentation: TelegramPresentationTheme
    let firstMessage: Message?
    let historyChannelCommentButton: Bool?
    let walletTransferData: ChatServicePayloads.WalletTransferData?
    let isSharable: Bool
    let isIncoming = false
    let hasBubble = false
    let canHasFloatingPhoto = false
    let itemType: ChatItemType = .Full(rank: nil, rankType: .none, header: .normal)
    var draftLiftAnchor: HostedRowResizeAnchor?

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    private let attributedText: NSAttributedString
    private let action: TelegramMediaActionType?
    private let widthInset: CGFloat
    private var prepared: PreparedText
    fileprivate var preparedWidth: CGFloat
    private var pendingWidth: CGFloat?
    private var selectableText: ChatHostSelectableText?
    private(set) lazy var reactionsLayout: ChatReactionsLayout? = {
        guard walletTransferData != nil, let message else { return nil }
        return ChatCompactReactions.layout(message, entry: entry, interaction: chatInteraction, presentation: presentation,
                                           isIncoming: message.isIncoming(context.account, renderType == .bubble), isList: renderType == .list,
                                           stateOverlayTextColor: presentation.colors.grayText) { [weak self] in
            guard let self else { return false }
            return ChatHistoryRowActions.reactionIsEligible(for: message, entry: self.entry, isPeerSavedMessages: self.chatInteraction.isPeerSavedMessages)
        }
    }()

    var message: Message? { firstMessage }
    var lastMessage: Message? { firstMessage }
    var messages: [Message] { firstMessage.map { [$0] } ?? [] }
    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var renderType: ChatItemRenderType { entry.renderType }
    var isBubbled: Bool { renderType == .bubble && presentation.wallpaper.wallpaper != .none }
    var isSelectedMessage: Bool {
        guard let message else { return false }
        return chatInteraction.presentation.isSelectedMessageId(message.id)
    }

    override var height: CGFloat {
        let textHeight = prepared.layout.size.height + (isBubbled ? 0 : 12)
        guard let walletTransferData else { return textHeight }
        return textHeight + walletTransferData.height + walletTransferSpacing + (isBubbled ? 9 : 0) + (reactionsLayout?.size.height ?? 0)
    }

    var walletTransferSpacing: CGFloat { (isBubbled ? 0 : 6) - ChatServicePayloads.WalletTransferData.textOverlap }

    override var backdorColor: NSColor { .clear }
    override var accessibilityLabel: String? { TGUIKitAccessibility.spokenText(attributedText) }
    override var accessibilityRole: NSAccessibility.Role? { .staticText }
    override var accessibilityIsSelected: Bool {
        firstMessage.map { chatInteraction.presentation.isSelectedMessageId($0.id) } ?? false
    }
    override var isSelectable: Bool { chatInteraction.chatLocation.threadMsgId != firstMessage?.id }

    override func accessibilityPerformPress() -> Bool {
        guard chatInteraction.presentation.selectionState != nil, isSelectable else { return false }
        toggleSelect()
        return true
    }

    var shouldBlurService: Bool { !context.isLite(.blur) && presentation.shouldBlurService && !isSelectedService }

    var serviceBackgroundColor: NSColor {
        Self.serviceBackgroundColor(presentation, walletTransfer: walletTransferData != nil)
    }

    private static func serviceBackgroundColor(_ presentation: TelegramPresentationTheme, walletTransfer: Bool) -> NSColor {
        guard walletTransfer else { return presentation.chatServiceItemColor }
        let color: NSColor
        switch presentation.controllerBackgroundMode {
        case .plain:
            color = presentation.colors.chatBackground
        case let .color(background):
            color = background
        default:
            return presentation.chatServiceItemColor
        }
        return color.blended(withFraction: 0.12, of: color.brightnessAdjustedColor) ?? presentation.chatServiceItemColor
    }

    static func action(in entry: ChatHistoryEntry) -> TelegramMediaAction? {
        guard case let .MessageEntry(message, _, _, _, _, _, _) = entry,
              message.media.count == 1, let media = message.media.first as? TelegramMediaAction else { return nil }
        switch media.action {
        case .addedMembers, .removedMembers, .joinedByLink, .joinedByRequest, .joinedChannel, .peerJoined,
             .joinedViaCommunity, .communityChanged(nil), .groupCreatorChange, .groupCreated, .photoUpdated(nil), .titleUpdated,
             .customText, .pinnedMessageUpdated, .channelMigratedFromGroup, .groupMigratedToChannel,
             .messageAutoremoveTimeoutUpdated, .historyScreenshot, .geoProximityReached, .setChatTheme,
             .setSameChatWallpaper, .copyProtectionToggle, .botDomainAccessGranted, .botAppAccessGranted,
             .botSentSecureValues, .attachMenuBotAllowed, .requestedPeer, .webViewData, .gameScore,
             .botInvite, .managedBotCreated, .topicCreated, .topicEdited, .todoCompletions, .todoAppendTasks,
             .pollOptionAppended, .pollOptionDeleted, .boostsApplied, .giveawayLaunched, .giveawayResults,
             .suggestedPostSuccess, .suggestedPostRefund, .paymentSent, .paymentRefunded, .gramTransfer:
            return media
        default:
            return nil
        }
    }

    static func lifetimeMessage(in entry: ChatHistoryEntry) -> Message? {
        guard case let .MessageEntry(message, _, _, _, _, _, _) = entry, message.media.count == 1, let media = message.media.first else { return nil }
        if media is TelegramMediaExpiredContent { return message }
        guard message.id.peerId.namespace == Namespaces.Peer.CloudUser, message.autoclearTimeout != nil,
              media is TelegramMediaImage || (media.isVideoFile && !media.isInstantVideo) else { return nil }
        return message
    }

    static func storyMentionMessage(in entry: ChatHistoryEntry) -> Message? {
        guard case let .MessageEntry(message, _, _, _, _, _, _) = entry, message.media.count == 1,
              let story = message.media.first as? TelegramMediaStory, story.isMention else { return nil }
        return message
    }

    static func handles(_ entry: ChatHistoryEntry) -> Bool {
        action(in: entry) != nil || lifetimeMessage(in: entry) != nil || storyMentionMessage(in: entry) != nil
    }

    static func storyMentionText(_ message: Message, isIncoming: Bool, isLoading: Bool) -> String {
        let name = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
        if message.isExpiredStory && !isLoading {
            return isIncoming ? L.chat.serviceStoryExpiredMentionTextIncoming : L.chat.serviceStoryExpiredMentionTextOutgoing(name)
        }
        return isIncoming ? L.chat.serviceStoryMentioned(name) : L.chat.serviceStoryMentionedYou(name)
    }

    static func lifetimeText(_ message: Message, accountPeerId: PeerId) -> String? {
        if let expired = message.media.first as? TelegramMediaExpiredContent {
            switch expired.data {
            case .image: return L.serviceMessage.expiredPhoto
            case .file: return L.serviceMessage.expiredVideo
            case .voiceMessage: return L.serviceMessage.expiredVoiceMessage
            case .videoMessage: return L.serviceMessage.expiredVideoMessage
            }
        }
        guard let author = message.author else { return nil }
        let name = author.displayTitle
        let isPhoto = message.anyMedia is TelegramMediaImage
        if author.id == accountPeerId {
            return isPhoto ? L.serviceMessage.desturctingPhotoYou(name) : L.serviceMessage.desturctingVideoYou(name)
        }
        return isPhoto ? L.serviceMessage.desturctingPhoto(name) : L.serviceMessage.desturctingVideo(name)
    }

    static func make(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, channelCommentButton: Bool? = nil, anyAction: Bool = false) -> ChatLoomHistoryServiceItem? {
        let actionMedia = action(in: entry) ?? (anyAction ? entry.message.flatMap { $0.media.count == 1 ? $0.media.first as? TelegramMediaAction : nil } : nil)
        let lifetime = actionMedia == nil ? lifetimeMessage(in: entry) : nil
        let storyMention = actionMedia == nil && lifetime == nil ? storyMentionMessage(in: entry) : nil
        guard anyAction || !Thread.isMainThread, actionMedia != nil || lifetime != nil || storyMention != nil,
              case let .MessageEntry(message, _, _, renderType, _, _, _) = entry else { return nil }
        let isSyntheticText: Bool
        if case .customText? = actionMedia?.action {
            isSyntheticText = entry.isFakeMessage
        } else {
            isSyntheticText = false
        }
        let isWalletTransfer: Bool
        if case .gramTransfer? = actionMedia?.action {
            isWalletTransfer = true
        } else {
            isWalletTransfer = false
        }
        guard anyAction || isSyntheticText || isWalletTransfer || (message.forwardInfo == nil && message.adAttribute == nil && message.htmlBubbleState == nil &&
              !message.flags.contains(.Unsent) && !message.flags.contains(.Failed) && !entry.isFakeMessage && entry.additionalData.updatingMedia == nil &&
              message.activeEphemeralReplacementMessage == nil && message.scheduleRepeatPeriod == nil &&
              message.pendingProcessingAttribute == nil && message.editedTime == nil &&
              !message.attributes.contains(where: {
                  $0 is RichTextMessageAttribute || $0 is ReactionsMessageAttribute || $0 is SourceReferenceMessageAttribute
                      || $0 is InlineBotMessageAttribute || $0 is EphemeralOutgoingMessageAttribute || $0 is ReplyMarkupMessageAttribute
              }) && !interaction.isLogInteraction && interaction.mode.customChatContents == nil) else { return nil }

        let context = interaction.interactionContext
        let text = NSMutableAttributedString()
        var walletTransferData: ChatServicePayloads.WalletTransferData?
        if let media = actionMedia {
            guard let content = ChatServiceContent.make(message: message, media: media, interaction: interaction, context: context, entry: entry, theme: presentation, text: text),
                  content.suggestChannelsData == nil, content.suggestPostHeader == nil, content.setThemeData == nil,
                  text.length > 0 else { return nil }
            if #available(macOS 10.15, *) {
                walletTransferData = content.walletTransferData
            }
            ChatServiceContent.applyBoldMarkup(to: text)
        } else if storyMention != nil, let story = message.media.first as? TelegramMediaStory {
            let loading = message.associatedStories[story.storyId] == nil && context.account.viewTracker.pendingMessageReferences.hasLoadingReferences(messageId: message.id)
            let line = storyMentionText(message, isIncoming: message.isIncoming(context.account, renderType == .bubble), isLoading: loading)
            _ = text.append(string: line, color: presentation.chatServiceItemTextColor, font: .normal(presentation.fontSize))
            if message.isExpiredStory && !loading {
                insertExpiredStoryIcon(into: text, color: presentation.chatServiceItemTextColor, font: .normal(presentation.fontSize))
            }
        } else {
            guard let line = lifetimeText(message, accountPeerId: context.peerId) else { return nil }
            _ = text.append(string: line, color: presentation.chatServiceItemTextColor, font: .normal(presentation.fontSize))
        }
        if LockdownContentPolicy.restricts(message) {
            removeRemoteEmbeddings(from: text)
        }
        guard anyAction || supported(text) else { return nil }

        let bubbled = renderType == .bubble && presentation.wallpaper.wallpaper != .none
        let sharable = isSharable(message, interaction: interaction)
        let vertical = entry.additionalData.monoforumState == .vertical
        let inset = textInset(message, interaction: interaction, bubbled: bubbled, vertical: vertical, sharable: sharable)
        let width = textWidth(size.width, bubbled: bubbled, vertical: vertical, inset: inset)
        let string = NSAttributedString(attributedString: text)
        let blur = !context.isLite(.blur) && presentation.shouldBlurService
        let blockColor = bubbled || walletTransferData != nil ? serviceBackgroundColor(presentation, walletTransfer: walletTransferData != nil) : nil
        guard let prepared = Self.prepare(string, width: width, blockColor: blockColor, blur: blur) else { return nil }
        return ChatLoomHistoryServiceItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message,
                                         sharable: sharable, action: actionMedia?.action,
                                         channelCommentButton: channelCommentButton, walletTransferData: walletTransferData,
                                         attributedText: string, inset: inset, width: width, prepared: prepared)
    }

    static func removeRemoteEmbeddings(from text: NSMutableAttributedString) {
        for sticker in embeddedStickers(in: text).reversed() where !isLocal(sticker.item) {
            var attributes = text.attributes(at: sticker.range.location, effectiveRange: nil)
            attributes.removeValue(forKey: TextInputAttributes.embedded)
            text.replaceCharacters(in: sticker.range, with: NSAttributedString(string: originalText(of: sticker.item), attributes: attributes))
        }
    }

    private static func originalText(of item: InlineStickerItem) -> String {
        guard case let .attribute(emoji) = item.source else { return "" }
        let isPlaceholder = emoji.emoji.hasPrefix("~~") && emoji.emoji.hasSuffix("~~")
        return isPlaceholder ? "\u{2026}" : emoji.emoji
    }

    private static func isLocal(_ item: InlineStickerItem) -> Bool {
        guard case let .attribute(emoji) = item.source, let resource = emoji.file?.resource else { return false }
        return resource is LocalBundleResource || resource is ForumTopicIconResource
    }

    static func insertExpiredStoryIcon(into text: NSMutableAttributedString, color: NSColor, font: NSFont) {
        let file = LocalAnimatedSticker.expired_story.monochromeFile
        text.insert(.initialize(string: clown, color: color, font: font), at: 0)
        text.addAttribute(TextInputAttributes.embedded, value: InlineStickerItem(source: .attribute(.init(fileId: file.fileId.id, file: file, emoji: clown))),
                          range: NSRange(location: 0, length: clown.utf16.count))
    }

    private static let attributes = ChatLoomTextBubble.AttributeKeys.base.union(ChatLoomTextBubble.AttributeKeys.links)

    private static func embeddedStickers(in text: NSAttributedString) -> [(range: NSRange, item: InlineStickerItem)] {
        var result: [(range: NSRange, item: InlineStickerItem)] = []
        text.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired) { value, range, _ in
            if let item = value as? InlineStickerItem { result.append((range, item)) }
        }
        return result
    }

    static func supported(_ text: NSAttributedString) -> Bool {
        var supported = true
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
            if attributes.contains(where: { !Self.attributes.contains($0.key.rawValue) && !($0.key == TextInputAttributes.embedded && $0.value is InlineStickerItem) }) {
                supported = false
                stop.pointee = true
            }
        }
        return supported
    }

    private static func isSharable(_ message: Message, interaction: ChatInteraction) -> Bool {
        let username = message.author?.addressName
        guard username == "reviews_bot" || username == "ReviewInsightsBot" else { return false }
        return !interaction.assistantLayout
            && !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
    }

    private static func hasPhoto(_ message: Message, interaction: ChatInteraction) -> Bool {
        if message.id.peerId == verifyCodePeerId { return true }
        if let peer = message.peers[message.id.peerId] {
            guard interaction.chatLocation.threadMsgId != message.id else { return false }
            if message.id.peerId == repliesPeerId && message.author?.id != interaction.interactionContext.peerId { return true }
            if message.author != nil, let channel = peer as? TelegramChannel, case let .broadcast(info) = channel.info {
                return info.flags.contains(.messagesShouldHaveProfiles)
            }
        }
        return interaction.isGlobalSearchMessage
    }

    private static func textInset(_ message: Message, interaction: ChatInteraction, bubbled: Bool, vertical: Bool, sharable: Bool) -> CGFloat {
        if bubbled {
            let avatarInset: CGFloat = hasPhoto(message, interaction: interaction) ? 36 : 0
            let actionInset: CGFloat = sharable || interaction.mode == .pinned ? 35 : 0
            return 13 + 84 + avatarInset + actionInset
        }
        let avatarAndDateInset: CGFloat = interaction.assistantLayout ? 0 : 46 + 20
        return 13 + 44 + avatarAndDateInset + (vertical ? 89 : 0)
    }

    private static func textWidth(_ width: CGFloat, bubbled: Bool, vertical: Bool, inset: CGFloat) -> CGFloat {
        let available = bubbled ? min(450, width - inset) : min(ChatCompactRowGeometry.listColumnMaxWidth, width) - inset
        return max(1, available - (vertical ? 80 : 0))
    }

    private static func prepare(_ text: NSAttributedString, width: CGFloat, blockColor: NSColor?, blur: Bool) -> PreparedText? {
        let range = NSRange(location: 0, length: text.length)
        var hasLinks = false
        text.enumerateAttribute(.link, in: range, options: .longestEffectiveRangeNotRequired) { value, _, stop in
            if value != nil {
                hasLinks = true
                stop.pointee = true
            }
        }
        let stickers = embeddedStickers(in: text)
        let shapingText: NSAttributedString
        if hasLinks || !stickers.isEmpty {
            let stripped = NSMutableAttributedString(attributedString: text)
            if hasLinks { stripped.removeAttribute(.link, range: range) }
            for sticker in stickers {
                stripped.removeAttribute(TextInputAttributes.embedded, range: sticker.range)
                stripped.addAttribute(.foregroundColor, value: NSColor.clear, range: sticker.range)
            }
            shapingText = stripped
        } else {
            shapingText = text
        }
        func withStickers(_ layout: LoomHostTextLayout) -> LoomHostTextLayout {
            guard !stickers.isEmpty else { return layout }
            let emojis: [(range: NSRange, id: String, rect: CGRect)] = stickers.compactMap { sticker in
                let color = text.attribute(.foregroundColor, at: sticker.range.location, effectiveRange: nil) as? NSColor ?? .white
                guard let rect = layout.embeddedRect(for: sticker.range), rect.width > 10,
                      let id = ChatLoomDrawnInlineEmoji.register(sticker.item, textColor: color) else { return nil }
                return (sticker.range, id, rect)
            }
            guard !emojis.isEmpty else { return layout }
            return LoomHostTextLayout(lines: layout.lines, origins: layout.origins, size: layout.size, lineHeight: layout.lineHeight,
                                      string: shapingText, paletteIdentity: 0, supported: true, emojis: emojis) ?? layout
        }
        guard let layout = TextSystem.prepareParagraph(shapingText, maxWidth: width, centered: true),
              layout.size.width > 0, let last = layout.origins.last else { return nil }
        guard let blockColor else { return PreparedText(layout: withStickers(layout), block: nil, blursBlock: blur) }
        let size = CGSize(width: layout.size.width + 20, height: last.y + layout.lineHeight + 2)
        let origins = layout.lines.enumerated().map { index, line -> CGPoint in
            let x = CGFloat(CTLineGetPenOffsetForFlush(line, 0.5, Double(size.width)))
            return CGPoint(x: x, y: layout.origins[index].y + 2)
        }
        guard let pillLayout = LoomHostTextLayout(lines: layout.lines, origins: origins, size: size, lineHeight: layout.lineHeight,
                                                  string: shapingText, paletteIdentity: 0, supported: true) else { return nil }
        let stickered = withStickers(pillLayout)
        let block = Self.blockImage(for: stickered, color: blockColor, blur: blur)
        return PreparedText(layout: stickered, block: block, blursBlock: blur)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                 message: Message, sharable: Bool, action: TelegramMediaActionType?,
                 channelCommentButton: Bool?, walletTransferData: ChatServicePayloads.WalletTransferData?,
                 attributedText: NSAttributedString, inset: CGFloat, width: CGFloat, prepared: PreparedText) {
        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.firstMessage = message
        self.isSharable = sharable
        self.action = action
        self.historyChannelCommentButton = channelCommentButton
        self.walletTransferData = walletTransferData
        self.attributedText = attributedText
        self.widthInset = inset
        self.preparedWidth = width
        self.prepared = prepared
        super.init(size, stableId: entry.stableId)
        self.oldWidth = size.width
        reactionsLayout?.measure(for: min(320, width))
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let bubbled = isBubbled
        let width = Self.textWidth(width, bubbled: bubbled, vertical: entry.additionalData.monoforumState == .vertical, inset: widthInset)
        reactionsLayout?.measure(for: min(320, width))
        guard width != preparedWidth else {
            pendingWidth = nil
            return true
        }
        let blockColor = bubbled || walletTransferData != nil ? serviceBackgroundColor : nil
        let blur = shouldBlurService
        if !Thread.isMainThread {
            if let prepared = Self.prepare(attributedText, width: width, blockColor: blockColor, blur: blur) {
                apply(prepared, width: width)
            }
        } else if width != pendingWidth {
            pendingWidth = width
            let text = attributedText
            Self.preparationQueue.async { [weak self] in
                let prepared = Self.prepare(text, width: width, blockColor: blockColor, blur: blur)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.pendingWidth == width else { return }
                    self.pendingWidth = nil
                    guard let prepared else { return }
                    let height = self.height
                    self.apply(prepared, width: width)
                    if self.height != height { self.noteHeightOfRow() }
                    self.redraw()
                }
            }
        }
        return true
    }

    private func apply(_ prepared: PreparedText, width: CGFloat) {
        self.prepared = prepared
        self.preparedWidth = width
        self.selectableText = nil
    }

    private var selectedPrepared: (width: CGFloat, prepared: PreparedText, text: ChatHostSelectableText)?

    private var isSelectedService: Bool {
        guard let id = firstMessage?.id, let state = chatInteraction.presentation.selectionState else { return false }
        return state.selectedIds.contains(id)
    }

    private var selectedVersion: (prepared: PreparedText, text: ChatHostSelectableText)? {
        guard isSelectedService else { return nil }
        if let cached = selectedPrepared, cached.width == preparedWidth { return (cached.prepared, cached.text) }
        let recolored = NSMutableAttributedString(attributedString: attributedText)
        recolored.addAttribute(.foregroundColor, value: presentation.colors.underSelectedColor, range: NSRange(location: 0, length: recolored.length))
        guard let prepared = Self.prepare(recolored, width: preparedWidth, blockColor: presentation.colors.accent, blur: false),
              !isBubbled || prepared.layout.size == self.prepared.layout.size else { return nil }
        let text = ChatHostSelectableText(host: prepared.layout, string: attributedText, interactions: LinkHooks.shared.globalLinkExecutor(), mayItems: false, disableTooltips: true)
        selectedPrepared = (preparedWidth, prepared, text)
        return (prepared, text)
    }

    var serviceText: ChatHostSelectableText {
        if let selected = selectedVersion { return selected.text }
        if let selectableText { return selectableText }
        let text = ChatHostSelectableText(host: prepared.layout, string: attributedText, interactions: LinkHooks.shared.globalLinkExecutor(), mayItems: false, disableTooltips: true)
        selectableText = text
        return text
    }

    var serviceBlockImage: CGImage? {
        if let selected = selectedVersion { return selected.prepared.block }
        guard isBubbled || walletTransferData != nil else { return nil }
        let blur = shouldBlurService
        if prepared.blursBlock == blur { return prepared.block }
        return Self.blockImage(for: prepared.layout, color: serviceBackgroundColor, blur: blur)
    }

    private static func blockImage(for layout: LoomHostTextLayout, color: NSColor, blur: Bool) -> CGImage? {
        let lineHeight = layout.lineHeight
        var widths = layout.lines.map(\.chatTrimmedWidth)
        for index in widths.indices.sorted(by: { widths[$0] > widths[$1] }) {
            for neighbor in [index - 1, index + 1] where widths.indices.contains(neighbor) && abs(widths[neighbor] - widths[index]) < 40 {
                widths[neighbor] = max(widths[neighbor], widths[index])
            }
        }
        let rects = widths.indices.map { index -> CGRect in
            let width = widths[index]
            return CGRect(x: floor((layout.size.width - 20 - width) / 2), y: layout.origins[index].y - 5,
                          width: width + 20, height: lineHeight + 5)
        }
        let drawnColor = blur ? color.withAlphaComponent(1) : color
        let radius = rects.count == 1 ? (lineHeight + 5) / 2 : 10
        return generateTextBlockImage(color: drawnColor, rects: rects, outerRadius: radius, innerRadius: .cornerRadius)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect {
        ChatLoomDrawnService.serviceTextFrame(size: prepared.layout.size, width: rowWidth, entry: entry)
    }

    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout? { nil }

    func toggleSelect() {
        guard let message, isSelectable else { return }
        chatInteraction.withToggledSelectedMessage { $0.withToggledSelectedMessage(message.id) }
    }

    private func reply() -> Bool {
        guard let message, isSelectable, chatInteraction.presentation.canReplyInRestrictedMode else { return false }
        chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
        return true
    }

    private func edit() -> Bool {
        guard let message, isSelectable, chatInteraction.presentation.state == .normal || chatInteraction.presentation.state == .editing,
              canEditMessage(message, chatInteraction: chatInteraction, context: context) else { return false }
        chatInteraction.beginEditingMessage(message)
        return true
    }

    private func forward() -> Bool {
        guard let message, !chatInteraction.presentation.isSelecting, canForwardMessage(message, chatInteraction: chatInteraction) else { return false }
        chatInteraction.forwardMessagesObserved([message], analyticsContext: chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId), entry: .rowAction)
        return true
    }

    private func react() -> Bool {
        guard let message else { return false }
        return ChatHistoryRowActions.performQuickReaction(for: message, entry: entry, interaction: chatInteraction)
    }

    override var menuAdditionView: Signal<Window?, NoError> {
        guard let message else { return .single(nil) }
        return ChatHistoryRowActions.reactionMenu(for: message, entry: entry, interaction: chatInteraction)
    }

    override var menuSideView: Signal<Window?, NoError> {
        guard let message else { return .single(nil) }
        return ChatHistoryRowActions.shortcutsMenu(for: message, interaction: chatInteraction)
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        guard let message, !context.isFrozen else { return .single([]) }
        return chatMenuItems(for: message, entry: entry, textLayout: nil, chatInteraction: chatInteraction)
    }

    var historyRowActions: ChatHistoryRowActions {
        ChatHistoryRowActions(stableId: stableId, timeDifference: context.timeDifference, isSelectable: isSelectable, sending: false, isFailed: false,
                              resendFailed: { _ in }, reply: { [weak self] in self?.reply() ?? false }, edit: { [weak self] in self?.edit() ?? false },
                              forward: { [weak self] in self?.forward() ?? false }, react: { [weak self] in self?.react() ?? false },
                              menuItems: { [weak self] _, point in self?.menuItems(in: point) ?? .single([]) },
                              menuAdditionView: { [weak self] in self?.menuAdditionView ?? .single(nil) },
                              menuSideView: { [weak self] in self?.menuSideView ?? .single(nil) }, menuPresentation: menuPresentation)
    }

    override func viewClass() -> AnyClass { ChatLoomHistoryServiceFallbackView.self }
}

private final class ChatLoomHistoryServiceFallbackView: HostedRowView {
    private let label = TextView(frame: .zero)
    private weak var displayedText: ChatHostSelectableText?

    required init(frame: NSRect) {
        super.init(frame: frame)
        label.isSelectable = false
        label.disableBackgroundDrawing = true
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:)") }

    override func set(item: HostedRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        updateLabel(width: frame.width)
    }

    override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        updateLabel(width: size.width)
    }

    private func updateLabel(width: CGFloat) {
        guard let item = item as? ChatLoomHistoryServiceItem else { return }
        let text = item.serviceText
        if displayedText !== text {
            displayedText = text
            let layout = TextViewLayout(text.attributedString, alignment: .center)
            layout.mayItems = false
            layout.interactions = text.interactions
            layout.measure(width: item.preparedWidth)
            if item.isBubbled {
                let color = item.presentation.chatServiceItemColor
                layout.generateAutoBlock(backgroundColor: item.shouldBlurService ? color.withAlphaComponent(1) : color)
            }
            label.blurBackground = item.shouldBlurService ? item.presentation.blurServiceColor : nil
            label.update(layout)
        }
        label.frame = item.drawnBubbleFrame(rowWidth: width)
    }

    override func doubleClick(in location: NSPoint) {
        if let item = item as? ChatLoomHistoryServiceItem, item.chatInteraction.presentation.state == .normal {
            _ = item.historyRowActions.reply()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let item = item as? ChatLoomHistoryServiceItem, item.chatInteraction.presentation.isSelecting {
            item.toggleSelect()
            return
        }
        super.mouseUp(with: event)
    }
}
