import Cocoa
import ChatCore
import LoomCore
import ChatHistoryModel
import ChatMessageContent
import CoreText
import LoomUI
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramMedia
import TelegramTheme
import TelegramUtils
import HostedRows
import InlineStickerLayer
import InputTextView
import LocalAnimations
import LoomAppKit; import FoundationUtils; import Colors
import Quartz.ImageKit

protocol ChatHistoryServiceRow: ChatHistoryMessageRow {
    func serviceLayout(width: CGFloat, textSize: CGSize) -> LoomRecord
    var serviceText: ChatHostSelectableText { get }
    var servicePill: Value { get }
}

final class ChatLoomHistoryServiceItem: HostedRowItem, ChatHistoryServiceRow, ChatServiceCardRow, ChatReactionsRow {
    private static let preparationQueue = DispatchQueue(label: "chat.history.service.text", qos: .userInitiated)

    private struct PreparedText {
        let layout: LoomHostTextLayout
        let contours: Value
        let singleLineMinWidth: CGFloat?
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

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }

    private let text: ChatTextSpans
    private let constraints: Value
    private var measurement: (width: CGFloat, layout: LoomRecord)?
    private var prepared: PreparedText
    fileprivate var preparedWidth: CGFloat
    private var pendingWidth: CGFloat?
    private var selectableText: ChatHostSelectableText?
    private(set) lazy var reactionsLayout: ChatReactionsLayout? = {
        guard walletTransferData != nil, let message else { return nil }
        return ChatCompactReactions.layout(message, entry: entry, interaction: chatInteraction, presentation: presentation,
                                           isIncoming: message.isIncoming(context.account, renderType == .bubble), isList: renderType == .list) { [weak self] in
            guard let self else { return false }
            return ChatHistoryRowActions.reactionIsEligible(for: message, entry: self.entry, isPeerSavedMessages: self.chatInteraction.isPeerSavedMessages)
        }
    }()

    var isBubbled: Bool { renderType == .bubble && presentation.wallpaper.wallpaper != .none }

    private static let geometry = ChatPresentationDocument("chat.history.separator.layout", bundle: .module)

    private static func plan(_ handler: String, _ arguments: [Value]) -> LoomRecord {
        guard case let .record(result)? = geometry.value(handler, arguments + [ChatHistoryMetrics.current.service], slot: "layout") else {
            preconditionFailure("Missing service layout")
        }
        return result
    }

    private static func dimensions(_ size: CGSize) -> Value {
        .record(["w": .double(size.width), "h": .double(size.height)])
    }

    private func measure(width: CGFloat, textSize: CGSize) -> LoomRecord {
        Self.plan("service", [.record([
            "w": .double(width), "text": Self.dimensions(textSize), "measured": .double(prepared.layout.size.height),
            "bubbled": .bool(isBubbled), "vertical": .bool(entry.additionalData.monoforumState == .vertical),
            "wallet": walletTransferData.map { Self.dimensions(CGSize(width: $0.width, height: $0.height)) } ?? .null,
            "reactions": Self.dimensions(reactionsLayout?.size ?? .zero)
        ])])
    }

    func serviceLayout(width: CGFloat, textSize: CGSize) -> LoomRecord {
        if let measurement, measurement.width == width, textSize == prepared.layout.size { return measurement.layout }
        return measure(width: width, textSize: textSize)
    }

    private func updateMeasurement() {
        measurement = (oldWidth, measure(width: oldWidth, textSize: prepared.layout.size))
    }

    override var height: CGFloat {
        serviceLayout(width: oldWidth, textSize: prepared.layout.size).dimension("height")
    }

    override var backdorColor: NSColor { .clear }
    override var accessibilityLabel: String? { text.spoken }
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

    var servicePill: Value {
        let base: NSColor?
        switch presentation.controllerBackgroundMode {
        case .plain: base = presentation.colors.chatBackground
        case let .color(background): base = background
        default: base = nil
        }
        let selected = selectedVersion
        return .record(["contours": selected?.prepared.contours ?? prepared.contours,
            "wallet": .bool(walletTransferData != nil), "selected": .bool(selected != nil), "selecting": .bool(isSelectedService),
            "base": base.map { .string(ChatLoomTextBubble.color($0)) } ?? .null,
            "lightness": base.map { .double(($0.usingColorSpace(.sRGB) ?? $0).lightness) } ?? .null,
            "accent": .string(ChatLoomTextBubble.color(presentation.colors.accent)),
            "background": .string(ChatLoomTextBubble.color(presentation.chatServiceItemColor)),
            "tint": .string(ChatLoomTextBubble.color(presentation.blurServiceColor)),
            "blur": .bool(presentation.shouldBlurService), "lite": .bool(context.isLite(.blur))])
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
        let text = ChatTextComposer()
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
            let line = ChatCompactServiceTexts.storyMention(message, isIncoming: message.isIncoming(context.account, renderType == .bubble), isLoading: loading)
            _ = text.append(string: line, color: presentation.chatServiceItemTextColor, font: .normal(presentation.fontSize))
            if message.isExpiredStory && !loading {
                insertExpiredStoryIcon(into: text, color: presentation.chatServiceItemTextColor, font: .normal(presentation.fontSize))
            }
        } else {
            guard let line = ChatCompactServiceTexts.lifetime(message, accountPeerId: context.peerId) else { return nil }
            _ = text.append(string: line, color: presentation.chatServiceItemTextColor, font: .normal(presentation.fontSize))
        }
        if LockdownContentPolicy.restricts(message) {
            removeRemoteEmbeddings(from: text)
        }

        let bubbled = renderType == .bubble && presentation.wallpaper.wallpaper != .none
        let sharable = isSharable(message, interaction: interaction)
        let constraints: Value = .record([
            "bubbled": .bool(bubbled), "wallet": .bool(walletTransferData != nil), "vertical": .bool(entry.additionalData.monoforumState == .vertical),
            "photo": .bool(hasPhoto(message, interaction: interaction)), "sharable": .bool(sharable),
            "pinned": .bool(interaction.mode == .pinned), "assistant": .bool(interaction.assistantLayout)
        ])
        let sizing = plan("serviceWidthPlan", [.double(size.width), constraints])
        let width = sizing.dimension("text")
        let spans = text.spans(color: presentation.chatServiceItemTextColor)
        guard Self.shape(spans, width: width)?.selectionText != nil,
              let prepared = Self.prepare(spans, width: width, pill: sizing["pill"] == .bool(true)) else { return nil }
        return ChatLoomHistoryServiceItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message,
                                         sharable: sharable,
                                         channelCommentButton: channelCommentButton, walletTransferData: walletTransferData,
                                         text: spans, constraints: constraints, sizing: sizing, prepared: prepared)
    }

    static func removeRemoteEmbeddings(from text: ChatTextComposer) {
        text.unembed { isLocal($0) ? nil : originalText(of: $0) }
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

    static func insertExpiredStoryIcon(into text: ChatTextComposer, color: NSColor, font: NSFont) {
        let file = LocalAnimatedSticker.expired_story.monochromeFile
        text.insert(.sticker(InlineStickerItem(source: .attribute(.init(fileId: file.fileId.id, file: file, emoji: clown))), color: color, font: font), at: 0)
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

    private static func shape(_ text: ChatTextSpans, width: CGFloat) -> LoomCoreTextLayout? {
        text.layout(width: width, alignment: .center, mode: .standard)
    }

    private static func prepare(_ text: ChatTextSpans, width: CGFloat, pill: Bool) -> PreparedText? {
        guard let core = shape(text, width: width), let shapingText = core.selectionText else { return nil }
        let shaped = core.host
        guard shaped.size.width > 0, !shaped.origins.isEmpty else { return nil }
        func withStickers(_ layout: LoomHostTextLayout) -> LoomHostTextLayout {
            guard !text.emojis.isEmpty else { return layout }
            let emojis: [(range: NSRange, id: String, rect: CGRect)] = text.emojis.compactMap { emoji in
                guard let rect = layout.embeddedRect(for: emoji.range), rect.width > 10,
                      let id = ChatLoomDrawnInlineEmoji.register(emoji.sticker, textColor: text.ink(at: emoji.range.location)) else { return nil }
                return (emoji.range, id, rect)
            }
            guard !emojis.isEmpty else { return layout }
            return LoomHostTextLayout(lines: layout.lines, origins: layout.origins, size: layout.size, lineHeight: layout.lineHeight,
                                      string: shapingText, paletteIdentity: 0, supported: true, emojis: emojis) ?? layout
        }
        guard let layout = LoomHostTextLayout(lines: shaped.lines, origins: shaped.origins, size: shaped.size, lineHeight: shaped.lineHeight,
                                              string: shapingText, paletteIdentity: 0, supported: true) else { return nil }
        let singleLineMinWidth: CGFloat?
        if layout.lines.count == 1, let line = layout.lines.first {
            let lineRange = CTLineGetStringRange(line)
            if lineRange.location == 0 && lineRange.length == shapingText.length {
                let typographic = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                singleLineMinWidth = ceil(max(layout.size.width, typographic)) + 1
            } else {
                singleLineMinWidth = nil
            }
        } else {
            singleLineMinWidth = nil
        }
        guard pill else { return PreparedText(layout: withStickers(layout), contours: .list([]), singleLineMinWidth: singleLineMinWidth) }
        let lines: Value = .list(layout.lines.enumerated().map { index, line in
            .record(["w": .double(line.chatTrimmedWidth), "h": .double(layout.lineHeight), "y": .double(layout.origins[index].y)])
        })
        guard let shape = ChatEmptyPeerItem.connectedPill(lines: lines, width: layout.size.width),
              let contours = shape["contours"] else { return nil }
        let size = CGSize(width: shape.dimension("w"), height: shape.dimension("h"))
        let top = shape.dimension("textY")
        let origins = layout.lines.enumerated().map { index, line -> CGPoint in
            let x = CGFloat(CTLineGetPenOffsetForFlush(line, 0.5, Double(size.width)))
            return CGPoint(x: x, y: layout.origins[index].y + top)
        }
        guard let pillLayout = LoomHostTextLayout(lines: layout.lines, origins: origins, size: size, lineHeight: layout.lineHeight,
                                                  string: shapingText, paletteIdentity: 0, supported: true) else { return nil }
        return PreparedText(layout: withStickers(pillLayout), contours: contours, singleLineMinWidth: singleLineMinWidth)
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                 message: Message, sharable: Bool,
                 channelCommentButton: Bool?, walletTransferData: ChatServicePayloads.WalletTransferData?,
                 text: ChatTextSpans, constraints: Value, sizing: LoomRecord, prepared: PreparedText) {
        self.entry = entry
        self.chatInteraction = interaction
        self.presentation = presentation
        self.firstMessage = message
        self.isSharable = sharable
        self.historyChannelCommentButton = channelCommentButton
        self.walletTransferData = walletTransferData
        self.text = text
        self.constraints = constraints
        self.preparedWidth = sizing.dimension("text")
        self.prepared = prepared
        super.init(size, stableId: entry.stableId)
        self.oldWidth = size.width
        reactionsLayout?.measure(for: sizing.dimension("reactions"))
        updateMeasurement()
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        let sizing = Self.plan("serviceWidthPlan", [.double(width), constraints])
        let width = sizing.dimension("text")
        reactionsLayout?.measure(for: sizing.dimension("reactions"))
        updateMeasurement()
        guard width != preparedWidth else {
            pendingWidth = nil
            return true
        }
        if let minWidth = prepared.singleLineMinWidth, width >= minWidth {
            pendingWidth = nil
            preparedWidth = width
            return true
        }
        let pill = sizing["pill"] == .bool(true)
        if !Thread.isMainThread {
            if let prepared = Self.prepare(text, width: width, pill: pill) {
                apply(prepared, width: width)
            }
        } else if width != pendingWidth {
            pendingWidth = width
            let text = self.text
            Self.preparationQueue.async { [weak self] in
                let prepared = Self.prepare(text, width: width, pill: pill)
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
        updateMeasurement()
    }

    private var selectedPrepared: (width: CGFloat, prepared: PreparedText, text: ChatHostSelectableText)?

    private var isSelectedService: Bool {
        guard let id = firstMessage?.id, let state = chatInteraction.presentation.selectionState else { return false }
        return state.selectedIds.contains(id)
    }

    private var selectedVersion: (prepared: PreparedText, text: ChatHostSelectableText)? {
        guard isSelectedService else { return nil }
        if let cached = selectedPrepared,
           cached.width == preparedWidth || cached.prepared.singleLineMinWidth.map({ preparedWidth >= $0 }) == true {
            return (cached.prepared, cached.text)
        }
        guard let prepared = Self.prepare(text.recolored(presentation.colors.underSelectedColor), width: preparedWidth, pill: true),
              !isBubbled || prepared.layout.size == self.prepared.layout.size else { return nil }
        let text = ChatHostSelectableText(host: prepared.layout, value: self.text, interactions: LinkHooks.shared.globalLinkExecutor(), mayItems: false)
        selectedPrepared = (preparedWidth, prepared, text)
        return (prepared, text)
    }

    var serviceText: ChatHostSelectableText {
        if let selected = selectedVersion { return selected.text }
        if let selectableText { return selectableText }
        let text = ChatHostSelectableText(host: prepared.layout, value: self.text, interactions: LinkHooks.shared.globalLinkExecutor(), mayItems: false)
        selectableText = text
        return text
    }

    var preparedTextSize: CGSize { prepared.layout.size }

    func fallbackLabel(_ text: ChatHostSelectableText) -> TelegramTextLayout {
        let layout = text.spans?.paragraph.layout(width: preparedWidth, alignment: .center)
            ?? TelegramTextLayout(LoomCoreTextBackend.Label(text.value.string, font: .normal(.text), color: presentation.chatServiceItemTextColor), width: preparedWidth, alignment: .center)
        return layout.selectable(interactions: text.interactions, mayItems: false)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect {
        serviceLayout(width: rowWidth, textSize: prepared.layout.size).frame("text")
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
}
