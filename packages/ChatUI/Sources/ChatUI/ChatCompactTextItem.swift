import Cocoa
import InAppSettings
import ChatHistoryModel
import ChatModeTypes
import DateUtils
import InputTextView
import InlineStickerLayer
import InstantPageRendering
import Localization
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import MessageUtils
import PremiumStatusViews
import HostedRows
import TGUIKit
import Quartz.ImageKit

final class ChatCompactTextItem: HostedRowItem, ChatFloatingAvatarRow, ChatCompactVerifiedRow, ChatReactionsRow {
    enum Preview {
        case message
        case news
    }

    let chatInteraction: ChatInteraction
    let entry: ChatHistoryEntry
    let context: any AccountContextProtocol
    let presentation: TelegramPresentationTheme
    let message: Message?
    let isIncoming: Bool
    let itemType: ChatItemType
    let historyChannelCommentButton: Bool?
    let isRead: Bool
    let isList: Bool
    let compactReply: ChatCompactReply?
    private let isPreview: Bool
    private let isLoadingStory: Bool
    private let hasNoBody: Bool
    let chrome: ChatCompactChrome.Layout
    let edit: ChatCompactChrome.Edit?
    let paid: ChatCompactChrome.Paid?
    let listHeader: ChatCompactChrome.Header?
    private(set) var listAuthor: ChatHostSelectableText?
    let leftInset: CGFloat
    private let verticalMonoforum: Bool
    var nameHide: String? { chrome.peer.map { $0.id.id._internalGetInt64Value() == 0 } == true ? L.chat.tooltipHiddenForwardName : nil }
    let sending: Bool
    let typingDraft: Bool
    let isThinking: Bool
    private let streamWindow: ChatCompactStreamReveal.Window?
    private var hiddenDateWidth: CGFloat?
    private let hidesTimestamp: Bool
    private var streamHeightDelta: CGFloat = 0
    let isFailed: Bool
    private let visibilityTitle: String?
    private var visibilityBadge: ChatCompactVisibilityBadge.Layout?
    private let pin: (icon: CGImage, frame: CGRect)?
    private var pinLead: CGFloat { pin?.frame.maxX ?? 0 }
    var draftLiftAnchor: HostedRowResizeAnchor?

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }
    let text: NSAttributedString
    private let strokeLinks: Bool
    private let highlight: NSRange?
    private lazy var interactions: TextViewInteractions = bodyInteractions()
    private(set) lazy var reactionsLayout: ChatReactionsLayout? = message.flatMap { message in
        ChatCompactReactions.layout(message, entry: entry, interaction: chatInteraction, presentation: presentation, isIncoming: isIncoming, isList: isList,
                                    canApply: { [weak self] in self?.reactionIsEligible ?? false })
    }
    let textLayout: FoldingTextLayout?
    let newsBodyLayout: TextViewLayout?
    let dateText: NSAttributedString?
    let mask: (CGImage, NSEdgeInsets)
    let neighbors: MessageBubbleImageNeighbors
    var bubbleMask: (CGImage, NSEdgeInsets) { mask }
    private(set) var shimmerMask: CGImage?
    let previewReply: ReplyModel?
    private(set) var geometry: ChatCompactRowGeometry?
    private(set) var body: ChatHostSelectableText?
    private var preparedFamilies: (body: ChatHostSelectableText, families: ChatLoomBubbleFamilies?)?
    private(set) var date: ChatHostSelectableText?
    private(set) var compactForward: ChatCompactForward.Header?
    private var truncatedAuthor: ChatHostSelectableText?
    private var measuredHeader: ChatCompactChrome.Header? {
        guard var header = chrome.header else { return nil }
        if let truncatedAuthor { header.author = truncatedAuthor }
        return header
    }
    private(set) var markup: ChatCompactChrome.Markup?
    private let spoilerColor: NSColor
    private let spoilerRevealed: Bool
    private let rich: Bool
    private var richBody: ChatCompactRichBody?
    let factCheckLayout: FactCheckMessageLayout?
    let original: WPArticleLayout?
    let webpageLayout: WPLayout?
    private var preview: WPLayout? { webpageLayout ?? original }
    var sendFlightCarriesEverything: Bool { webpageLayout == nil && original == nil && factCheckLayout == nil && richPage == nil && visibilityTitle == nil }
    private var webpageAbove: Bool { webpageLayout != nil && message?.webpagePreviewAttribute?.leadingPreview == true }

    func webpageFrame(content: CGRect) -> CGRect? {
        guard let webpageLayout else { return nil }
        return CGRect(origin: CGPoint(x: content.minX, y: webpageAbove ? content.minY + 1 : content.maxY - webpageLayout.size.height), size: webpageLayout.size)
    }
    private var richPage: InstantPage?
    private var richShowsMore: Bool = false
    private var richStreaming: Bool = false
    private var richDraftGroups: [TypingDraftBlockGroup] = []
    private(set) var richCostMap: InstantPageV2RevealCostMap?
    private var revealProgress: RichDraftRevealProgress?
    private(set) var showMoreLayout: TextViewLayout?
    private var showMoreWidth: CGFloat?
    private(set) var richLayout: InstantPageV2Layout?
    private(set) var richTheme: InstantPageTheme?
    private var richLayoutWidth: CGFloat?
    private(set) var richTrailingTextTop: CGFloat?
    private var hasRichTrailingText: Bool { richPage != nil && !richStreaming && textLayout == nil && message?.text.isEmpty == false && text.length > 0 }
    private var measuredWidth: CGFloat = 0
    private var measuredSelecting = false
    private var selecting: Bool { isList && chatInteraction.presentation.selectionState != nil }

    init?(_ initialSize: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, channelCommentButton: Bool?, preview: Preview? = nil) {
        let context = interaction.interactionContext
        guard case let .MessageEntry(message, _, isRead, renderType, entryItemType, _, _) = entry else { return nil }
        let isList = renderType == .list
        let isPreview = preview != nil
        let isNewsPreview = preview == .news
        let itemType = isList && message.id.peerId == context.peerId ? ChatItemType.Full(rank: nil, rankType: .none, header: .normal) : entryItemType
        let isIncoming = message.isIncoming(context.account, !isList)
        let chatKind: ChatCompactChrome.Chat?
        if isNewsPreview {
            guard isList, ChatCompactTextEntry.newsPreviewEligible(message, contentSettings: context.contentSettings) else { return nil }
            chatKind = nil
        } else if isPreview {
            guard ChatCompactTextEntry.previewEligible(entry, message: message, context: context) else { return nil }
            if interaction.isMemberTagPreview {
                chatKind = .group
            } else if isList || message.peers[message.id.peerId] is TelegramUser {
                chatKind = .user
            } else {
                return nil
            }
        } else {
            guard ChatCompactTextEntry.eligible(entry, interaction: interaction, context: context) else { return nil }
            chatKind = nil
        }
        self.isPreview = isPreview
        self.isList = isList
        self.chatInteraction = interaction
        self.entry = entry
        self.context = context
        self.presentation = presentation
        self.message = message
        self.itemType = itemType
        self.historyChannelCommentButton = channelCommentButton
        self.isIncoming = isIncoming
        self.compactReply = isPreview ? nil : ChatCompactReply(message, entry: entry, interaction: interaction, presentation: presentation,
                                             incoming: isIncoming, bubbled: !isList, hasBubble: !isList, includesSummary: true)
        let forward = isNewsPreview ? nil : ChatCompactForward.source(message, entry: entry, interaction: interaction, presentation: presentation, incoming: isIncoming)
        let psa = !isNewsPreview && message.forwardInfo?.psaType != nil
        guard let showsForward = isNewsPreview ? false : ChatCompactChrome.showsForward(message, accountPeerId: context.peerId), !showsForward || forward != nil || (isList && psa) else { return nil }
        let forwardShare = !isNewsPreview && ChatCompactForward.canShare(message, incoming: isIncoming, interaction: interaction)
        let verticalMonoforum = entry.additionalData.monoforumState == .vertical
        self.verticalMonoforum = verticalMonoforum
        self.leftInset = ChatCompactRowGeometry.leftInset + ChatCompactRowGeometry.monoforumLeadingInset(vertical: verticalMonoforum, isIncoming: isIncoming, isList: isList)
        let delivery = ChatCompactChrome.Delivery.state([message], updating: entry.additionalData.updatingMedia != nil)
        self.isFailed = delivery.failed
        self.sending = delivery.sending
        self.visibilityTitle = ChatCompactVisibilityBadge.title(message, incoming: isIncoming)
        let typingDraft = ChatCompactTextEntry.typingDraft(message)
        self.typingDraft = typingDraft
        self.hidesTimestamp = ChatCompactChrome.hidesTimestamp(message, mode: interaction.mode, isIncoming: isIncoming, isList: isList)
        if !isNewsPreview, message.tags.contains(.pinned) {
            let icon = isList ? presentation.icons.chat_pinned_message : isIncoming ? presentation.icons.chat_pinned_message_bubble_incoming : presentation.icons.chat_pinned_message_bubble_outgoing
            var rect = NSMakeSize(.greatestFiniteMagnitude, ChatCompactRowGeometry.rightHeight).bounds.focus(icon.backingSize)
            rect.origin.x = 2
            self.pin = (icon, rect)
        } else {
            self.pin = nil
        }
        if isNewsPreview {
            self.chrome = .init(chat: .user, peer: nil, header: nil, avatarInset: 0)
            self.listHeader = nil
        } else if isList {
            guard let chat = chatKind ?? ChatCompactChrome.chat(message, interaction: interaction, isIncoming: isIncoming, allowsForum: true, verified: true, status: true, listText: true) else { return nil }
            let profiles = ChatCompactChrome.hasProfiles(message)
            let peer: Peer?
            if psa {
                peer = message.forwardInfo?.author ?? ChatCompactChrome.savedPeer(message, context: context)
            } else if ChatCompactChrome.authorChat(message.id.peerId, accountPeerId: context.peerId) {
                peer = ChatCompactChrome.savedPeer(message, context: context)
            } else if profiles {
                peer = message.author
            } else {
                peer = message.chatPeer(context.peerId)
            }
            var chrome = ChatCompactChrome.Layout(chat: chat, peer: peer, header: nil, avatarInset: 0)
            if chat == .channel {
                let channel = ChatCompactChrome.channel(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: true, profiles: profiles)
                if channel == nil, message.attributes.contains(where: { $0 is ViewCountMessageAttribute }) { return nil }
                chrome.channel = channel
                if ChatCompactChrome.hasComments(message, interaction: interaction, button: channelCommentButton) {
                    guard let comments = ChatCompactChrome.comments(message, isLoading: entry.additionalData.isThreadLoading, presentation: presentation) else { return nil }
                    chrome.comments = comments
                }
            } else {
                guard let views = ChatCompactChrome.views(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: true) else { return nil }
                chrome.channel = views
            }
            if showsForward {
                chrome.forward = forward
                chrome.forwardShare = forwardShare
                chrome.forwardHasTrailingInset = ChatCompactForward.hasTrailingInset(entry)
            }
            chrome.reviewsShare = chat != .channel && ChatCompactChrome.reviewsShare(message, peer: peer, interaction: interaction)
            if ChatCompactChrome.authorChat(message.id.peerId, accountPeerId: context.peerId) {
                chrome.source = ChatCompactChrome.savedSource(message, interaction: interaction)
            }
            let markupSource = ChatCompactChrome.markupSource(message, entry: entry, presentation: presentation, isIncoming: isIncoming)
            guard markupSource.supported else { return nil }
            chrome.markup = markupSource.source
            chrome.markupInset = ChatHistoryMetrics.defaultContentInnerInset
            self.chrome = chrome
            if case .Full = itemType, let peer {
                self.listHeader = ChatCompactChrome.listHeader(message, peer: peer, itemType: itemType, interaction: interaction,
                                                               presentation: presentation, isIncoming: isIncoming, psa: psa)
            } else {
                self.listHeader = nil
            }
        } else {
            self.listHeader = nil
            guard var chrome = ChatCompactChrome.layout(message, itemType: itemType, interaction: interaction, presentation: presentation, isIncoming: isIncoming, chatKind: chatKind, allowsForum: true, bubbledText: true, status: true,
                                                         lead: entry.additionalData.messageEffect == nil ? 0 : 16) else { return nil }
            chrome.reviewsShare = chrome.chat != .channel && ChatCompactChrome.reviewsShare(message, peer: chrome.peer, interaction: interaction)
            if chrome.chat != .channel {
                guard let views = ChatCompactChrome.views(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: false,
                                                          lead: entry.additionalData.messageEffect == nil ? 0 : 16) else { return nil }
                chrome.channel = views
            }
            if showsForward {
                chrome.forward = forward
                chrome.forwardShare = forwardShare
                chrome.forwardHasTrailingInset = ChatCompactForward.hasTrailingInset(entry)
            }
            if chrome.chat == .channel, ChatCompactChrome.hasComments(message, interaction: interaction, button: channelCommentButton) {
                guard let comments = ChatCompactChrome.comments(message, isLoading: entry.additionalData.isThreadLoading, presentation: presentation) else { return nil }
                chrome.comments = comments
            }
            let markupSource = ChatCompactChrome.markupSource(message, entry: entry, presentation: presentation, isIncoming: isIncoming)
            guard markupSource.supported else { return nil }
            chrome.markup = markupSource.source
            self.chrome = chrome
        }
        let editLead = chrome.channel?.rightLead ?? (isList || entry.additionalData.messageEffect == nil ? 0 : 16)
        guard let edit = isNewsPreview ? .some(nil) : ChatCompactChrome.edit(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming,
                                                lead: (pin?.frame.maxX ?? 0) + editLead, isList: isList) else { return nil }
        self.edit = typingDraft ? nil : edit
        guard let paid = ChatCompactChrome.paid(message, presentation: presentation, isIncoming: isIncoming, lead: edit?.lead ?? editLead, isList: isList) else { return nil }
        self.paid = paid
        if typingDraft, pin != nil || paid != nil || chrome.channel != nil || entry.additionalData.messageEffect != nil || isFailed || sending { return nil }
        var read = isRead
        if let peer = coreMessageMainPeer(message) as? TelegramUser, peer.botInfo != nil || peer.id == context.peerId, !peer.flags.contains(.isSupport) {
            read = true
        }
        self.isRead = read
        if let factCheck = message.factCheckAttribute, case .Loaded = factCheck.content {
            let wp = WPLayoutPresentation(text: presentation.chat.textColor(isIncoming, !isList),
                                          activity: presentation.chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: !isList),
                                          link: presentation.chat.linkColor(isIncoming, !isList), selectText: presentation.chat.selectText(isIncoming, !isList),
                                          ivIcon: presentation.chat.instantPageIcon(isIncoming, !isList, presentation: presentation), renderType: isList ? .list : .bubble,
                                          pattern: presentation.chat.webPreviewPattern(message))
            self.factCheckLayout = FactCheckMessageLayout(message, factCheck: factCheck, context: context, presentation: wp, chatInteraction: interaction,
                                                          revealed: entry.additionalData.factCheckRevealed)
        } else {
            self.factCheckLayout = nil
        }

        if let content = ChatCompactTextEntry.editedOriginal(message, entry: entry, interaction: interaction) {
            let wp = WPLayoutPresentation(text: presentation.chat.textColor(isIncoming, !isList),
                                          activity: presentation.chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: !isList),
                                          link: presentation.chat.linkColor(isIncoming, !isList), selectText: presentation.chat.selectText(isIncoming, !isList),
                                          ivIcon: presentation.chat.instantPageIcon(isIncoming, !isList, presentation: presentation), renderType: isList ? .list : .bubble,
                                          pattern: presentation.chat.webPreviewPattern(message))
            self.original = WPArticleLayout(with: content, context: context, chatInteraction: interaction, parent: message, fontSize: presentation.fontSize, presentation: wp,
                                            approximateSynchronousValue: false, downloadSettings: entry.additionalData.automaticDownload.settings,
                                            autoplayMedia: entry.autoplayMedia, theme: presentation, mayCopyText: !message.isCopyProtected(cachedData: interaction.presentation.cachedData))
        } else {
            self.original = nil
        }
        if case let .content(loaded)? = ChatCompactTextEntry.webpage(message, entry: entry, interaction: interaction) {
            let preview = ChatWebpagePreview(loaded, message: message)
            let content = preview.content
            let wp = WPLayoutPresentation(text: presentation.chat.textColor(isIncoming, !isList),
                                          activity: presentation.chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: !isList),
                                          link: presentation.chat.linkColor(isIncoming, !isList), selectText: presentation.chat.selectText(isIncoming, !isList),
                                          ivIcon: presentation.chat.instantPageIcon(isIncoming, !isList, presentation: presentation), renderType: isList ? .list : .bubble,
                                          pattern: presentation.chat.webPreviewPattern(message))
            let mayCopy = !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
            let settings = entry.additionalData.automaticDownload.settings
            let layout: WPLayout?
            switch preview.kind {
            case .article?:
                layout = WPArticleLayout(with: content, context: context, chatInteraction: interaction, parent: message, fontSize: presentation.fontSize, presentation: wp,
                                         approximateSynchronousValue: false, downloadSettings: settings, autoplayMedia: entry.autoplayMedia, theme: presentation, mayCopyText: mayCopy)
            case .media?:
                layout = WPMediaLayout(with: content, context: context, chatInteraction: interaction, parent: message, fontSize: presentation.fontSize, presentation: wp,
                                       approximateSynchronousValue: false, downloadSettings: settings, autoplayMedia: entry.autoplayMedia, theme: presentation, mayCopyText: mayCopy,
                                       uniqueGift: preview.uniqueGift)
            case nil:
                layout = nil
            }
            (layout as? WPMediaLayout)?.parameters?.isProtected = !mayCopy || message.containsSecretMedia
            self.webpageLayout = layout.flatMap { layout in
                layout.measure(width: ChatCompactRowGeometry.webpageBlockWidth)
                return ChatLoomDrawnWebpage.eligible(layout) ? layout : nil
            }
        } else {
            self.webpageLayout = nil
        }
        if let document = ChatCompactTextEntry.richDocument(message, entry: entry) {
            let page = document.page
            let shown = isIncoming && !entry.additionalData.canHighlightLinks ? instantPageForSuspiciousSender(page) : page
            let accent = presentation.chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: !isList).main
            let theme = ChatInstantPageTheme.buildInstantPageTheme(for: presentation, isIncoming: isIncoming, isBubbled: !isList, quoteAccentColor: accent)
            let probe = Self.layoutRich(shown, width: 320, theme: theme, presentation: presentation, isIncoming: isIncoming, bubbled: !isList, entry: entry)
            guard Self.richDrawable(probe, page: shown, theme: theme, presentation: presentation, isIncoming: isIncoming, bubbled: !isList, entry: entry,
                                    photo: .init(message: message, account: context.account, copyProtected: false)) else { return nil }
            self.richPage = shown
            self.richShowsMore = document.showsMore
            self.richStreaming = document.streaming
            self.richDraftGroups = document.draftGroups
            self.richTheme = theme
        } else {
            self.richPage = nil
        }

        let chat = presentation.chat
        let bubbled = !isList
        let replacement = ChatCompactTextEntry.replacementText(message, entry: entry)
        let hasBlocks = message.restrictedText(context.contentSettings) == nil && ChatCompactTextEntry.hasBlocks(message, replacement: replacement)
        if self.richPage != nil, !isNewsPreview, !message.text.isEmpty, hasBlocks { return nil }
        let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void = { [weak interaction] peerId, toChat, postId, initialAction in
            interaction?.openInfoFromMessage(peerId, toChat, postId, toChat ? (initialAction ?? .source(message.id, nil)) : initialAction, message: message)
        }
        let entities: [MessageAttribute] = replacement.map { [TextEntitiesMessageAttribute(entities: $0.entities)] } ?? (hasBlocks ? message.attributes : (message.textEntitiesAttribute.map { [$0] as [MessageAttribute] } ?? []))
        let copy = ChatMessageEntities.makeMessageEntities(with: entities, for: replacement?.text ?? message.text, message: message, context: context, fontSize: presentation.fontSize,
                                                       openInfo: openInfo, botCommand: interaction.sendPlainText, hashtag: interaction.hashtag, applyProxy: interaction.applyProxy,
                                                       textColor: chat.textColor(isIncoming, bubbled), linkColor: chat.linkColor(isIncoming, bubbled),
                                                       monospacedPre: chat.monospacedPreColor(isIncoming, bubbled), monospacedCode: chat.monospacedCodeColor(isIncoming, bubbled),
                                                       mediaDuration: hasBlocks ? ChatMessageTimecode.mediaDuration(for: message) : nil,
                                                       blockColor: chat.blockColor(context.peerNameColors, message: message, isIncoming: isIncoming, bubbled: bubbled),
                                                       isDark: presentation.colors.isDark, bubbled: bubbled, codeSyntaxData: entry.additionalData.codeSyntaxData,
                                                       loadCodeSyntax: interaction.interactionEnqueueCodeSyntax,
                                                       openPhoneNumber: interaction.openPhoneNumberContextMenu, openTonAddress: interaction.openTonAddressContextMenu,
                                                       ignoreLinks: !entry.additionalData.canHighlightLinks && isIncoming)
        if message.id.peerId.namespace == Namespaces.Peer.SecretChat {
            ChatHistoryLink.detectLinks(copy, type: [.Links, .Mentions], context: context, color: chat.linkColor(isIncoming, bubbled), openInfo: interaction.openInfo)
        }
        self.strokeLinks = chat.strokeLinks(isIncoming, bubbled)
        if LockdownContentPolicy.restricts(message) {
            copy.removeAttribute(TextInputAttributes.customEmoji, range: copy.range)
        } else {
            InlineStickerItem.apply(to: copy, associatedMedia: message.associatedMedia)
        }
        copy.removeWhitespaceFromQuoteAttribute()
        let body: NSAttributedString
        if let restricted = message.restrictedText(context.contentSettings) {
            body = .initialize(string: restricted, color: presentation.colors.grayText, font: .italic(presentation.fontSize))
        } else {
            body = copy
        }
        self.text = body
        let loadingStory = ChatCompactTextEntry.isLoadingStory(message, context: context)
        self.isLoadingStory = loadingStory
        self.hasNoBody = body.length == 0 && ChatCompactTextEntry.hasNoBody(message, loading: loadingStory)
        self.spoilerColor = isList ? chat.textColor(isIncoming, false) : chat.grayText(isIncoming, true)
        self.spoilerRevealed = interaction.presentation.interfaceState.revealedSpoilers.contains(message.id)
        self.rich = ChatCompactRichBody.applies(to: body)
        self.highlight = entry.additionalData.highlightFoundText.flatMap { rangeOfSearch($0.query, in: body.string) }
        let contents = interaction.mode.customChatContents
        let assistantAnswer = !isPreview && self.richPage == nil && isIncoming && contents?.kind.isAIAssistant == true
        let thinking = assistantAnswer && contents?.isThinking(message) == true
        let revealKey = AnyHashable(message.stableId)
        if !isPreview, self.richPage == nil, typingDraft || (assistantAnswer && (thinking || contents?.isStreaming(message) == true)) {
            ChatCompactStreamReveal.begin(revealKey)
        }
        let streamWindow = thinking || isPreview || self.richPage != nil ? nil : ChatCompactStreamReveal.update(revealKey, text: body.string)
        self.isThinking = thinking
        self.streamWindow = streamWindow.flatMap { $0.reveal(at: CACurrentMediaTime()) == nil ? nil : $0 }
        let animatesText = message.restrictedText(context.contentSettings) == nil && (thinking || self.streamWindow != nil)
        if isNewsPreview {
            self.newsBodyLayout = TextViewLayout(body, selectText: chat.selectText(isIncoming, bubbled), strokeLinks: strokeLinks,
                                                 alwaysStaticItems: true, mayItems: !message.isCopyProtected(cachedData: interaction.presentation.cachedData),
                                                 spoilerColor: spoilerColor, isSpoilerRevealed: spoilerRevealed)
            self.textLayout = nil
        } else if hasBlocks || animatesText {
            self.newsBodyLayout = nil
            let mayItems = !message.isCopyProtected(cachedData: interaction.presentation.cachedData)
            let spoilerColor = isList ? chat.textColor(isIncoming, false) : chat.grayText(isIncoming, true)
            let isSpoilerRevealed = interaction.presentation.interfaceState.revealedSpoilers.contains(message.id)
            let layout = FoldingTextLayout.make(copy, context: context, revealed: entry.additionalData.quoteRevealed, takeLayout: { [weak interaction] string in
                let layout = TextViewLayout(string, selectText: chat.selectText(isIncoming, !isList), strokeLinks: chat.strokeLinks(isIncoming, !isList), alwaysStaticItems: true,
                                            disableTooltips: false, mayItems: mayItems, spoilerColor: spoilerColor, isSpoilerRevealed: isSpoilerRevealed, onSpoilerReveal: {
                    interaction?.update({ $0.updatedInterfaceState({ $0.withRevealedSpoiler(message.id) }) })
                })
                return layout
            })
            layout.applyRanges(selectManager.findAll(entry.stableId))
            self.textLayout = layout
        } else {
            self.newsBodyLayout = nil
            self.textLayout = nil
        }

        let time = TimeInterval(message.timestamp) - context.timeDifference
        let dateText: NSAttributedString?
        if !isNewsPreview, ChatCompactTextItem.showsDate(interaction) {
            let stamp: String
            if message.attributes.contains(where: { $0 is ChatQueuedMessageAttribute }) {
                stamp = L.aiAssistant.chatContentsQueuedMessage
            } else {
                stamp = ChatCompactChrome.primaryEdit(message, interaction: interaction)?.time ?? ChatCompactChrome.botPrefix(message) + ChatCompactTextItem.repeatPrefix(message) + DateSelectorUtil.chatDateFormatter.string(from: Date(timeIntervalSince1970: time))
            }
            dateText = .initialize(string: stamp, color: isList ? presentation.colors.grayText : chat.grayText(isIncoming, true), font: isList ? .normal(.short) : .normal(.small))
        } else {
            dateText = nil
        }
        self.dateText = typingDraft || hidesTimestamp || thinking ? nil : dateText
        self.hiddenDateWidth = typingDraft ? dateText.map {
            let layout = TextViewLayout($0, maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            return layout.layoutSize.width
        } : nil

        let mergedAbove: Bool
        let mergedBelow: Bool
        switch itemType {
        case let .Short(_, _, header):
            mergedAbove = header == .short
            mergedBelow = true
        case let .Full(_, _, header):
            mergedAbove = header == .short
            mergedBelow = false
        }
        let keyboard = !isList && message.isHasInlineKeyboard
        self.neighbors = ChatCompactChrome.isThreadRoot(message, interaction: interaction) ? .extracted : ChatHistoryMetrics.bubbleNeighbors(mergedAbove: mergedAbove, mergedBelow: mergedBelow || keyboard, side: keyboard)
        self.mask = messageBubbleMaskImage(incoming: isIncoming, neighbors: self.neighbors)
        if isPreview, !isNewsPreview, let reply = message.replyAttribute, let source = message.associatedMessages[reply.messageId] {
            let colors = chat.replyTitle(message: message, incoming: isIncoming, bubbled: bubbled, hasBubble: bubbled, context: context, presentation: presentation)
            let palette = presentation.colors
            let enabledText = bubbled ? (isIncoming ? palette.chatReplyTextEnabledBubble_incoming : palette.chatReplyTextEnabledBubble_outgoing) : palette.chatReplyTextEnabled
            let icon = bubbled ? (isIncoming ? presentation.icons.message_quote_bubble_incoming : presentation.icons.message_quote_bubble_outgoing) : presentation.icons.message_quote_accent
            let background = bubbled ? chat.backgroundColor(isIncoming, true) : palette.background
            let accessory = ChatAccessoryPresentation(background: background, colors: colors, enabledText: enabledText, disabledText: colors.main,
                                                      quoteIcon: icon, pattern: chat.replyPattern(message), giftEmojiFileId: chat.replyGiftEmojiId(message), app: presentation)
            self.previewReply = ReplyModel(message: message, replyMessageId: reply.messageId, context: context, replyMessage: source, presentation: accessory)
        } else {
            self.previewReply = nil
        }
        super.init(initialSize, stableId: entry.stableId)
        if let newsBodyLayout {
            restrictCopying(interactions, message: message, layout: newsBodyLayout, chatInteraction: interaction)
            newsBodyLayout.interactions = interactions
        }
        (webpageLayout as? WPMediaLayout)?.parameters?.showMedia = { [weak self] message in
            self?.openWebpageMedia(message)
        }
        if let textLayout {
            restrictCopying(interactions, message: message, layout: textLayout, chatInteraction: interaction)
            textLayout.set(interactions)
        }
    }

    var messages: [Message] { message.map { [$0] } ?? [] }
    var firstMessage: Message? { message }
    var lastMessage: Message? { message }
    var renderType: ChatItemRenderType { isList ? .list : .bubble }
    var isBubbled: Bool { !isList }
    var hasBubble: Bool { !isList }
    var isSharable: Bool {
        message?.isScheduledMessage != true && (chrome.channel?.share == true || chrome.forwardShare || chrome.reviewsShare || webpageLayout?.content.type == "proxy")
    }

    override func ownerDidUpdate() {
        super.ownerDidUpdate()
        webpageLayout?.historyModel = owner as? ChatLoomHistoryModel
    }

    static func richDrawable(_ probe: InstantPageV2Layout, page: InstantPage, theme: InstantPageTheme, presentation: TelegramPresentationTheme, isIncoming: Bool, bubbled: Bool,
                             entry: ChatHistoryEntry, photo: ChatLoomDrawnRichTextContent.PhotoSource) -> Bool {
        var layouts = [probe]
        var toggled = entry.additionalData.detailsExpanded
        var current = probe
        for _ in 0 ..< 4 {
            let collapsed = collapsedIndices(current)
            guard !collapsed.isEmpty else { break }
            toggled.formSymmetricDifference(collapsed)
            current = layoutRich(page, width: 320, theme: theme, presentation: presentation, isIncoming: isIncoming, bubbled: bubbled, entry: entry, toggled: toggled)
            layouts.append(current)
        }
        for layout in layouts {
            var content = ChatLoomDrawnRichTextContent(theme: theme, photo: photo, hostsMedia: true)
            guard content.map(layout, at: .zero), content.hasText else { return false }
        }
        return true
    }

    private static func collapsedIndices(_ layout: InstantPageV2Layout) -> Set<Int> {
        var result = Set<Int>()
        for item in layout.items {
            switch item {
            case let .details(details):
                if !details.isExpanded { result.insert(details.index) }
                if let inner = details.innerLayout { result.formUnion(collapsedIndices(inner)) }
            case let .blockQuoteDecoration(quote):
                if let disclosure = quote.disclosure, !disclosure.isExpanded { result.insert(disclosure.index) }
            default:
                break
            }
        }
        return result
    }

    private func richBleedClip(bubble: CGRect) -> ChatLoomDrawnRichTextContent.BleedClip? {
        guard !isList, let richLayout, richLayout.items.contains(where: { $0.frame.minX < -0.5 }), let corners = richDocumentMediaCorners else { return nil }
        let addition = ChatCompactRowGeometry.additionInset
        var body = CGRect(x: bubble.minX + (isIncoming ? addition : 0), y: bubble.minY, width: bubble.width - addition, height: bubble.height)
        body = body.insetBy(dx: 1, dy: 0)
        body.origin.y += 1
        body.size.height -= 1
        return .init(rect: body, corners: corners)
    }

    static func layoutRich(_ page: InstantPage, width: CGFloat, theme: InstantPageTheme, presentation: TelegramPresentationTheme, isIncoming: Bool, bubbled: Bool,
                           entry: ChatHistoryEntry, toggled: Set<Int>? = nil, reveal: Bool = false, draftGroups: [TypingDraftBlockGroup] = []) -> InstantPageV2Layout {
        let collageMosaic: (([Media], CGFloat) -> [CGRect])? = entry.message.map { parent in
            { medias, maxWidth in
                let messages = medias.enumerated().map { i, media in
                    parent.withUpdatedMedia([media]).withUpdatedStableId(UInt32(truncatingIfNeeded: i &+ 1))
                        .withUpdatedId(MessageId(peerId: parent.id.peerId, namespace: Namespaces.Message.Local, id: MessageId.Id(i)))
                }
                let grouped = GroupedLayout(messages, type: .photoOrVideo)
                grouped.measure(NSMakeSize(maxWidth, min(maxWidth, 320.0)), spacing: 2.0)
                return (0 ..< grouped.count).map { grouped.frame(at: $0) }
            }
        }
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
            author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)))
        return layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: width, horizontalInset: 0, theme: theme,
                                   toggledDetails: toggled ?? entry.additionalData.detailsExpanded, fitToWidth: true, computeRevealCharacterRects: reveal,
                                   codeSyntaxThemeKeys: ChatHistoryUIHooks.shared.generateSyntaxThemeParams(presentation, bubbled, isIncoming),
                                   codeTextColor: presentation.chat.monospacedPreColor(isIncoming, bubbled),
                                   collageMosaic: collageMosaic,
                                   mediaBleed: bubbled ? ChatCompactRowGeometry.bubbleInset - 1 : 0,
                                   unsupportedStyle: ChatUnsupportedPapercutStyle.make(presentation: presentation, isBubbled: bubbled, tornEdges: true),
                                   buttonsEnabled: entry.additionalData.canHighlightLinks || !isIncoming, draftBlockGroups: draftGroups)
    }

    private func openWebpageMedia(_ message: Message) {
        if let webpage = message.media.first as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content, let story = content.story {
            chatInteraction.openStory(message.id, story.storyId)
            return
        }
        showChatGallery(context: context, message: message, interactionDelegate, (webpageLayout as? WPMediaLayout)?.parameters, type: .alone,
                        chatMode: chatInteraction.mode, chatLocation: chatInteraction.chatLocation, cachedPeerData: chatInteraction.presentation.cachedData,
                        analyticsContext: chatInteraction.captureAnalyticsContext())
    }
    var canHasFloatingPhoto: Bool { !isThreadRoot && isIncoming && !chatInteraction.mode.isSavedMode && (chrome.avatarInset > 0 || (listHeader != nil && !chatInteraction.assistantLayout) || (isList && verifyCodeAvatar)) }
    var peer: Peer? { chrome.peer }

    func openInfo() {
        guard let peer = chrome.peer, peer.id.id._internalGetInt64Value() != 0, let message else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: message)
    }

    static func showsDate(_ interaction: ChatInteraction) -> Bool {
        interaction.mode.customChatContents.map { $0.kind.isLocalConversation } ?? true
    }

    var fullDate: String? {
        guard let message, dateText != nil else { return nil }
        let date = DateSelectorUtil.chatFullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp) - context.timeDifference))
        return (chrome.channel?.fullDatePrefix ?? "") + date + (edit?.fullDateSuffix ?? "") + ChatCompactForward.dateSuffix(message)
    }

    var countdownText: String? {
        guard let message, let attribute = message.autoremoveAttribute, let begin = attribute.countdownBeginTime, let fullDate else { return nil }
        let left = Int(begin) + Int(attribute.timeout) - Int(chatInteraction.interactionContext.timestamp)
        guard left >= 0 else { return nil }
        return fullDate + "\n\n" + L.chat.contextMenuAutoDelete(smartTimeleftText(left))
    }

    var compactVerification: Peer? { (chrome.header ?? listHeader)?.verification }

    var isSelectedMessage: Bool {
        guard let message else { return false }
        return chatInteraction.presentation.isSelectedMessageId(message.id)
    }

    override var isSelectable: Bool {
        guard let message, chatInteraction.chatLocation.threadMsgId != message.id else { return false }
        return !Namespaces.Message.allEphemeral.contains(message.id.namespace)
    }
    override var height: CGFloat { geometry?.height ?? 0 }

    var listCommentsFrame: CGRect? {
        guard isList, let comments = chrome.comments, let geometry else { return nil }
        let height = ChatCompactChrome.Comments.height
        return CGRect(x: geometry.contentFrame.minX, y: geometry.height - 2 - height, width: max(geometry.contentSize.width, comments.width + 10), height: height)
    }
    override var instantlyResize: Bool { isPreview }

    override func viewClass() -> AnyClass {
        isPreview ? ChatPreviewTextRowView.self : super.viewClass()
    }

    func previewBodyLayout() -> TextViewLayout? {
        guard let geometry else { return nil }
        if let newsBodyLayout { return newsBodyLayout }
        let layout = menuTextLayout()
        layout.interactions = interactions
        layout.strokeLinks = strokeLinks
        layout.measure(width: geometry.blockWidth)
        return layout
    }
    override var backdorColor: NSColor { .clear }

    override func isEqual(_ object: Any?) -> Bool {
        guard let object = object as? ChatCompactTextItem else { return false }
        return entry == object.entry
    }

    override func makeSize(_ width: CGFloat = .greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        guard width.isFinite, width > 0 else { return result }
        if measuredWidth != width || geometry == nil || measuredSelecting != selecting {
            measure(width)
        }
        return result
    }

    private func measure(_ width: CGFloat) {
        measuredWidth = width
        measuredSelecting = selecting
        let dateHost = hidesTimestamp ? nil : dateText.flatMap { ChatCompactTextLayout.body($0, maxWidth: 10000) }
        let insets = chrome.insets
        let right = right(date: dateHost?.size)
        let listFrames = isList ? ChatCompactRowGeometry.rightFrames(right, isIncoming: isIncoming, isList: true, leading: paid?.lead ?? edit?.lead ?? (insets.rightLead + pinLead)) : nil
        let listDateWidth = listHeader.map { _ in
            hidesTimestamp ? listFrames?.width ?? 0 : dateHost?.size.width ?? hiddenDateWidth ?? 20
        }
        var blockWidth: CGFloat
        if let frames = listFrames {
            blockWidth = ChatCompactRowGeometry.listBlockWidth(rowWidth: width, rightWidth: typingDraft ? 0 : frames.width, dateWidth: listDateWidth,
                                                               leadingInset: leftInset - ChatCompactRowGeometry.leftInset,
                                                               avatarColumn: ChatCompactChrome.listAvatarColumn(chatInteraction)) - insets.forwardInset - insets.forwardTrailingInset
            if let listHeader {
                listAuthor = listHeader.truncatedAuthor(width: blockWidth - (listHeader.badge?.layoutSize.width ?? 0) - listHeader.boostWidth - listHeader.verificationInset - listHeader.statusWidth - frames.width)
            }
        } else {
            blockWidth = verticalMonoforum ? ChatCompactRowGeometry.textBlockWidth(rowWidth: width - insets.forwardInset, avatarInset: insets.avatarInset, verticalMonoforum: true,
                                                                                    isIncoming: isIncoming, sideButtons: insets.sideButtons) - insets.forwardTrailingInset
                : ChatCompactCardGeometry.blockWidth(rowWidth: width, chrome: insets)
        }
        if let preview {
            if !isList { blockWidth = min(blockWidth, ChatCompactRowGeometry.webpageBlockWidth) }
            preview.measure(width: blockWidth)
            if !isList { blockWidth = min(preview.size.width, blockWidth) }
        }
        let chat = presentation.chat
        let selectText = chat.selectText(isIncoming, !isList)
        let content: ChatCompactRowGeometry.Body
        if let newsBodyLayout {
            newsBodyLayout.measure(width: blockWidth)
            content = .init(size: newsBodyLayout.layoutSize, lastLine: nil, forcesLine: false)
        } else if let richPage, let richTheme {
            guard dateText == nil || dateHost != nil else {
                geometry = nil
                date = nil
                shimmerMask = nil
                return
            }
            if richLayoutWidth != blockWidth || richLayout == nil {
                let reveal = isRevealAnimationActive
                let layout = Self.layoutRich(richPage, width: blockWidth, theme: richTheme, presentation: presentation, isIncoming: isIncoming, bubbled: !isList, entry: entry,
                                             reveal: reveal, draftGroups: richDraftGroups)
                richLayout = layout
                richCostMap = reveal ? layout.computeRevealCostMap() : nil
                richLayoutWidth = blockWidth
            }
            let layout = richLayout ?? InstantPageV2Layout(contentSize: .zero, items: [], detailsIndices: [])
            if richShowsMore {
                if showMoreLayout == nil || richLayoutWidth != showMoreWidth {
                    let more = TextViewLayout(.initialize(string: L.chat.richTextShowMore, color: chat.linkColor(isIncoming, !isList),
                                                          font: .normal(richTheme.textCategories.paragraph.font.size)), maximumNumberOfLines: 1)
                    more.measure(width: blockWidth)
                    more.maskBlockImage = more.generateBlock(backgroundColor: NSColor.black.withAlphaComponent(0.4))
                    showMoreLayout = more
                    showMoreWidth = blockWidth
                }
            } else {
                showMoreLayout = nil
            }
            streamHeightDelta = 0
            var richContent: ChatCompactRowGeometry.Body
            if richStreaming {
                let revealed = loomRevealedRichContentSize
                var bottomInset: CGFloat = 0
                if let progress = resolvedRevealProgress, let costMap = richCostMap, let first = layout.items.first,
                   costMap.revealedItemsMaxY(revealedCount: progress.cursor, layout: layout, draftCursors: progress.draftCursors) > first.frame.maxY {
                    bottomInset = 6
                }
                richContent = .init(size: CGSize(width: min(layout.contentSize.width, revealed.width), height: layout.contentSize.height),
                                    lastLine: nil, forcesLine: false)
                streamHeightDelta = revealed.height - layout.contentSize.height - 4 + bottomInset
            } else if let more = showMoreLayout {
                richContent = .init(size: CGSize(width: max(layout.contentSize.width, more.layoutSize.width),
                                                 height: layout.contentSize.height + ChatLoomDrawnRichText.showMoreTopInset + more.layoutSize.height + ChatHistoryMetrics.defaultContentInnerInset),
                                    lastLine: (more.layoutSize.width, true), forcesLine: false)
            } else {
                let last = lastTextLineFrameV2IfLastItemIsText(in: layout)
                var lines = 0
                for item in layout.items {
                    if case let .text(text) = item { lines += text.textItem.lines.count }
                }
                let separate = !isList && last == nil && dateText != nil
                richContent = .init(size: CGSize(width: layout.contentSize.width, height: layout.contentSize.height + (separate ? 0 : ChatHistoryMetrics.defaultContentInnerInset)),
                                    lastLine: last.map { ($0.maxX, lines <= 1) }, forcesLine: last == nil)
            }
            richTrailingTextTop = nil
            if hasRichTrailingText {
                guard let host = rich ? richHost(blockWidth) : ChatCompactTextLayout.body(text, maxWidth: blockWidth, decorations: decorations) else {
                    geometry = nil
                    body = nil
                    date = nil
                    shimmerMask = nil
                    return
                }
                if body?.host.size != host.size || body?.host.origins != host.origins {
                    body = ChatHostSelectableText(host: host, string: text, interactions: interactions, mayItems: mayItems,
                                                  alwaysStaticItems: true, selectText: selectText)
                }
                let more = showMoreLayout.map { ChatLoomDrawnRichText.showMoreTopInset + $0.layoutSize.height } ?? 0
                let top = layout.contentSize.height + more + ChatHistoryMetrics.defaultContentInnerInset
                let trailing = ChatCompactRowGeometry.Body(host)
                richTrailingTextTop = top
                richContent = .init(size: CGSize(width: max(richContent.size.width, host.size.width), height: top + host.size.height),
                                    lastLine: trailing.lastLine, forcesLine: trailing.forcesLine)
            }
            content = richContent
        } else if let textLayout {
            guard dateText == nil || dateHost != nil else {
                geometry = nil
                date = nil
                shimmerMask = nil
                return
            }
            textLayout.measure(width: blockWidth)
            content = Self.body(textLayout)
        } else if hasNoBody {
            body = nil
            content = .init(size: isLoadingStory ? Self.loadingStorySize(blockWidth: blockWidth) : .zero, lastLine: nil, forcesLine: false)
        } else {
            guard let host = rich ? richHost(blockWidth) : ChatCompactTextLayout.body(text, maxWidth: blockWidth, decorations: decorations), dateText == nil || dateHost != nil else {
                geometry = nil
                body = nil
                date = nil
                shimmerMask = nil
                return
            }
            if body?.host.size != host.size || body?.host.origins != host.origins {
                body = ChatHostSelectableText(host: host, string: text, interactions: interactions, mayItems: mayItems,
                                              alwaysStaticItems: true, selectText: selectText)
            }
            content = .init(host)
        }
        if ChatCompactTextEntry.showsShimmer(entry) {
            let layout = TextViewLayout(text, strokeLinks: strokeLinks)
            layout.interactions = interactions
            layout.measure(width: blockWidth)
            shimmerMask = layout.generateBlock(backgroundColor: .blackTransparent).1
        } else {
            shimmerMask = nil
        }
        if date == nil, let dateHost, let dateText {
            date = ChatHostSelectableText(host: dateHost, string: dateText, interactions: TextViewInteractions(), mayItems: false, selectText: selectText)
        }
        compactForward = ChatCompactForward.measure(chrome.forward, blockWidth: blockWidth)
        var reactions: ChatCompactRowGeometry.Reactions?
        if newsBodyLayout == nil, let layout = reactionsLayout {
            let rightWidth = hidesTimestamp ? listFrames?.width ?? 0 : ChatCompactRowGeometry.rightFrames(right, isIncoming: isIncoming, isList: isList, leading: pinLead).width
            layout.measure(for: isList ? max(content.size.width, blockWidth - rightWidth) : blockWidth)
            reactions = .init(size: layout.size, lastLineWidth: layout.lastLineSize.width, oneLine: layout.oneLine)
        }
        if let frames = listFrames {
            factCheckLayout?.measure(for: max(content.size.width, blockWidth - frames.width))
        } else {
            factCheckLayout?.measure(for: max(content.size.width, 220))
        }
        var rowInsets = chrome.insets(forward: compactForward)
        if let lead = paid?.lead ?? edit?.lead {
            rowInsets.rightLead = lead
        } else {
            rowInsets.rightLead += pinLead
        }
        truncatedAuthor = isList ? nil : chrome.header?.truncatedAuthor(blockWidth: blockWidth)
        if let truncatedAuthor, let header = chrome.header {
            rowInsets.headerHeight += truncatedAuthor.layoutSize.height - header.author.layoutSize.height
            rowInsets.nameWidth += truncatedAuthor.layoutSize.width - header.author.layoutSize.width
        }
        if let listAuthor {
            rowInsets.headerHeight += listAuthor.layoutSize.height + ChatCompactRowGeometry.listAuthorInset
        }
        var input = ChatCompactRowGeometry.Input(rowWidth: width, isIncoming: isIncoming, sideButtons: isList ? 0 : insets.sideButtons, text: content, right: typingDraft ? nil : right, chrome: rowInsets,
                                                isList: isList, listAvatarColumn: ChatCompactChrome.listAvatarColumn(chatInteraction), selecting: selecting,
                                                listDateWidth: listDateWidth, reactions: reactions, reply: compactReply, verticalMonoforum: verticalMonoforum)
        visibilityBadge = visibilityTitle.map {
            ChatCompactVisibilityBadge.Layout(title: $0, color: presentation.colors.greenUI, maxWidth: blockWidth, scale: presentation.scaleFactor)
        }
        input.visibilityBadge = visibilityBadge?.size
        if let reply = previewReply {
            let base = ChatCompactRowGeometry(input)
            let inset = ChatCompactRowGeometry.innerInset
            reply.measureSize(isList ? blockWidth : max(blockWidth - inset, 200), sizeToFit: true)
            let fill = isList ? base.contentSize.width : base.bubbleFrame.width - inset
            if reply.size.width < fill {
                reply.measureSize(fill, sizeToFit: false)
            }
            input.replySize = reply.size
        }
        input.widensForMarkup = chrome.markup != nil
        input.factCheck = factCheckLayout?.size
        input.centeredThread = isThreadRoot
        input.webpage = preview?.size
        input.webpageAbove = webpageAbove
        input.tightTop = richPage != nil
        input.heightDelta = streamHeightDelta + expiredStoryStampDelta(right: input.right)
        if !isList, preview != nil || compactForward != nil, let header = chrome.header {
            var probeInput = input
            probeInput.chrome.nameWidth = 0
            let probe = ChatCompactRowGeometry(probeInput)
            let limit = probe.bubbleFrame.width - ChatCompactRowGeometry.innerInset - 8
            let current = truncatedAuthor ?? header.author
            if header.nameWidth - header.author.layoutSize.width + current.layoutSize.width > limit + 8, let fitted = header.truncatedAuthor(blockWidth: limit) {
                truncatedAuthor = fitted
                input.chrome.nameWidth = header.nameWidth - header.author.layoutSize.width + fitted.layoutSize.width
                input.chrome.headerHeight = rowInsets.headerHeight - current.layoutSize.height + fitted.layoutSize.height
            }
        }
        geometry = ChatCompactRowGeometry(input)
        if let source = chrome.markup, let geometry {
            let content = geometry.contentSize.width
            let width = !isList ? geometry.bubbleFrame.width - ChatCompactRowGeometry.additionInset : preview != nil || content >= 200 ? content : max(content, min(geometry.blockWidth, 320))
            markup = ChatCompactChrome.markup(source, width: width, scale: System.backingScale)
            if markup == nil {
                self.geometry = nil
            }
        } else {
            markup = nil
        }
    }

    private var decorations: ChatCompactTextLayout.Decorations? {
        guard highlight != nil || !ChatCompactTextItem.plain(text) else { return nil }
        return .init(strokeLinks: strokeLinks, isDomainLink: interactions.isDomainLink,
                     vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]),
                     highlight: highlight.map { ($0, presentation.colors.accentIcon.withAlphaComponent(0.5).cgColor) })
    }

    private func richHost(_ width: CGFloat) -> LoomHostTextLayout? {
        richBody = ChatCompactRichBody(text, width: width, selectText: presentation.chat.selectText(isIncoming, !isList), strokeLinks: strokeLinks,
                                       mayItems: mayItems, spoilerColor: spoilerColor, spoilerRevealed: spoilerRevealed)
        return richBody?.host
    }

    static func repeatPrefix(_ message: Message) -> String {
        guard let period = message.scheduleRepeatPeriod else { return "" }
        let text: String
        switch period {
        case 60: text = L.chat.messageRepeat1Min
        case 300: text = L.chat.messageRepeat5Min
        case 86400: text = L.chat.messageRepeatDaily
        case 7 * 86400: text = L.chat.messageRepeatWeekly
        case 14 * 86400: text = L.chat.messageRepeatBiweekly
        case 30 * 86400: text = L.chat.messageRepeatMonthly
        case 91 * 86400: text = L.chat.messageRepeatEvery3Months
        case 182 * 86400: text = L.chat.messageRepeatEvery6Months
        case 365 * 86400: text = L.chat.messageRepeatYearly
        default: text = ""
        }
        return text + " "
    }

    static func plain(_ text: NSAttributedString) -> Bool {
        var plain = true
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
            if !attributes.keys.allSatisfy({ ChatLoomTextBubble.AttributeKeys.base.contains($0.rawValue) }) {
                plain = false
                stop.pointee = true
            }
        }
        return plain
    }

    private func bodyFamilies(_ host: LoomHostTextLayout) -> ChatLoomBubbleFamilies? {
        var used: ChatLoomBubbleFamilies = []
        var supported = true
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
            for key in attributes.keys {
                let name = key.rawValue
                if ChatLoomTextBubble.AttributeKeys.base.contains(name) { continue }
                if ChatLoomTextBubble.AttributeKeys.links.contains(name) {
                    used.insert(.links)
                } else if ChatLoomTextBubble.AttributeKeys.entities.contains(name) {
                    used.insert(.entities)
                } else if rich, ChatLoomDrawnHostText.keys.contains(name) {
                    used.insert(.richText)
                } else {
                    supported = false
                    stop.pointee = true
                    return
                }
            }
        }
        guard supported else { return nil }
        if !host.backgroundFills.isEmpty { used.insert(.links) }
        if !host.fills.isEmpty { used.insert(.entities) }
        return used
    }

    private static func body(_ layout: FoldingTextLayout) -> ChatCompactRowGeometry.Body {
        let size = layout.size
        if layout.lastLineIsRtl {
            return .init(size: size, lastLine: nil, forcesLine: true)
        }
        if layout.lastLineIsBlock {
            return .init(size: size, lastLine: (size.width, false), forcesLine: false)
        }
        return .init(size: size, lastLine: layout.lastLine.map { ($0.frame.width, layout.linesCount == 1) }, forcesLine: false)
    }

    private var mayItems: Bool {
        guard let message else { return true }
        return !message.isCopyProtected(cachedData: chatInteraction.presentation.cachedData)
    }


    var stateIcon: CGImage? {
        isIncoming || sending || isFailed || typingDraft || chatInteraction.isLogInteraction ? nil : isList ? presentation.icons.chatReadMarkOutBubble1 : presentation.icons.chatReadMarkInBubble1_outgoing
    }

    var readIcon: CGImage? {
        stateIcon != nil && isRead ? isList ? presentation.icons.chatReadMarkOutBubble2 : presentation.icons.chatReadMarkInBubble2_outgoing : nil
    }

    private func right(date: CGSize?) -> ChatCompactRowGeometry.Right {
        ChatCompactRowGeometry.Right(date: date, state: stateIcon?.backingSize, read: readIcon?.backingSize, sending: sending && !isFailed,
                                     failed: isFailed ? presentation.icons.sentFailed.backingSize : nil, effect: historyMessageEffect != nil, hidesDate: hidesTimestamp)
    }

    private func bodyInteractions() -> TextViewInteractions {
        let interactions: TextViewInteractions = LinkHooks.shared.globalLinkExecutor()
        let messageId = message?.id
        interactions.processURL = { [weak chatInteraction] link in
            guard let messageId else { return }
            chatInteraction?.processMessageLink(link, messageId: messageId)
        }
        interactions.copy = {
            selectManager.copy(selectManager)
            return !selectManager.isEmpty
        }
        interactions.copyToClipboard = { text in
            copyToClipboard(text)
        }
        interactions.topWindow = { [weak self] in
            self?.reactionMenu() ?? .single(nil)
        }
        interactions.menuItems = { [weak self] type in
            guard let self, let message = self.message else { return .complete() }
            return chatMenuItems(for: message, entry: self.entry, textLayout: (self.menuTextLayout(), type), chatInteraction: self.chatInteraction)
        }
        return interactions
    }

    func configureRichTextLinks(_ layout: TextViewLayout) {
        layout.mayItems = mayItems
        layout.interactions.processURL = { [weak self] value in
            guard let self, let message = self.message, let link = value as? ChatLoomDrawnRichTextHost.Link else { return }
            let url = link.item.url
            guard !self.isIncoming || self.entry.additionalData.canHighlightLinks || url.hasPrefix("tel:") else { return }
            let interaction = self.chatInteraction
            if let address = link.item.tonAddress {
                if address.utf8.count == 48 { interaction.openTonAddressContextMenu(address) }
            } else if url.hasPrefix("tg://user?id=") {
                if case let .mention(peerId) = chatRichTextEditorLink(url) { interaction.openInfo(peerId, false, nil, nil) }
            } else if url.hasPrefix("tel:") {
                interaction.openPhoneNumberContextMenu(String(url.dropFirst("tel:".count)))
            } else {
                let confirm = url != link.displayed && !url.hasPrefix("#")
                let value = ChatHistoryLink.inApp(for: url as NSString, context: interaction.interactionContext,
                                                  openInfo: interaction.openInfo, hashtag: interaction.hashtag,
                                                  command: interaction.sendPlainText, applyProxy: interaction.applyProxy, confirm: confirm)
                interaction.processMessageLink(value, messageId: message.id)
            }
        }
    }

    private var richBlocks: [String: (entry: ChatLoomDrawnRichTextHost.Entry, block: ChatHostSelectableText)] = [:]
    private var richBlocksNext: [String: (entry: ChatLoomDrawnRichTextHost.Entry, block: ChatHostSelectableText)] = [:]

    func richSelectable(_ entry: ChatLoomDrawnRichTextHost.Entry, placeholder: TextViewLayout, id: String) -> ChatHostSelectableText? {
        configureRichTextLinks(placeholder)
        let selectText = presentation.chat.selectText(isIncoming, !isList)
        if let cached = richBlocks[id], cached.entry.size == entry.size, cached.entry.origins == entry.origins, cached.entry.string.isEqual(to: entry.string),
           cached.block.mayItems == mayItems, cached.block.selectText == selectText {
            richBlocksNext[id] = cached
            return cached.block
        }
        guard let host = entry.host(id: "selectable", palette: 0, layout: placeholder)?.layout else { return nil }
        let blockInteractions = bodyInteractions()
        blockInteractions.processURL = placeholder.interactions.processURL
        let block = ChatHostSelectableText(host: host, string: entry.string, interactions: blockInteractions, mayItems: mayItems, alwaysStaticItems: true,
                                           selectText: selectText, disableTooltips: true)
        richBlocksNext[id] = (entry, block)
        blockInteractions.menuItems = { [weak self, weak block] type in
            guard let self, let message = self.message else { return .complete() }
            let layout: ChatDrawnSelectableText
            if let block, block.selectedRange.hasSelectText { layout = block } else { layout = self.menuTextLayout() }
            return chatMenuItems(for: message, entry: self.entry, textLayout: (layout, type), chatInteraction: self.chatInteraction)
        }
        return block
    }

    private func expiredStoryStampDelta(right: ChatCompactRowGeometry.Right?) -> CGFloat {
        guard hasNoBody, let right, message.map(ChatHistoryReply.isExpiredStoryMessage) == true else { return 0 }
        return ChatCompactRowGeometry.rightFrames(right, isIncoming: isIncoming, isList: isList, leading: pinLead).size.height / 2
    }

    static func loadingStorySize(blockWidth: CGFloat) -> CGSize {
        let side = max(1, min(blockWidth, 320))
        return CGSize(width: side * 9 / 16, height: side)
    }

    private static var loadingStoryMasks: [String: CGImage] = [:]

    static func loadingStoryMask(size: CGSize) -> CGImage? {
        let key = "\(size.width)x\(size.height)@\(System.backingScale)"
        if let cached = loadingStoryMasks[key] { return cached }
        guard let mask = generateImage(size, contextGenerator: { size, context in
                  context.clear(CGRect(origin: .zero, size: size))
                  context.setFillColor(NSColor.black.cgColor)
                  context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: 8, cornerHeight: 8, transform: nil))
                  context.fillPath()
              }, scale: System.backingScale),
              let flipped = ChatLoomDrawnPoll.flippedBlock(mask) else { return nil }
        if loadingStoryMasks.count >= 6 { loadingStoryMasks.removeAll(keepingCapacity: true) }
        loadingStoryMasks[key] = flipped
        return flipped
    }

    private func addLoadingStoryPlaceholder(frame: CGRect, extras: inout ChatLoomTextBubble.Extras) -> Bool {
        guard ChatLoomTextBubble.valid(frame), let flipped = Self.loadingStoryMask(size: frame.size) else { return false }
        extras.boxes.append(ChatLoomTextBubble.Box(frame: frame, color: presentation.colors.grayForeground, radius: 8, bar: nil))
        extras.shimmer = ChatLoomTextBubble.Check(image: flipped, frame: frame)
        return true
    }

    private func menuTextLayout() -> TextViewLayout {
        if let textLayout { return textLayout.merged }
        let layout = TextViewLayout(text, selectText: presentation.chat.selectText(isIncoming, !isList), alwaysStaticItems: true, mayItems: mayItems)
        if let body {
            layout.selectedRange = body.selectedRange
        }
        return layout
    }

    private var reactionIsEligible: Bool {
        guard let message, !ChatMessageEligibility.isUnsupported(message) else { return false }
        return ChatHistoryRowActions.reactionIsEligible(for: message, entry: entry, isPeerSavedMessages: chatInteraction.isPeerSavedMessages)
    }

    private func reactionMenu() -> Signal<Window?, NoError> {
        guard let message, !ChatMessageEligibility.isUnsupported(message) else { return .single(nil) }
        return ChatHistoryRowActions.reactionMenu(for: message, entry: entry, interaction: chatInteraction)
    }

    private func replyAction() -> Bool {
        guard chatInteraction.presentation.canReplyInRestrictedMode, let message, ChatCompactVisibilityBadge.allowsReply(message, accountPeerId: context.peerId),
              chatInteraction.chatLocation.threadMsgId != message.id else { return false }
        chatInteraction.setupReplyMessage(message, .init(messageId: message.id, quote: nil, innerSubject: nil))
        return true
    }

    private func editAction() -> Bool {
        guard chatInteraction.presentation.state == .normal || chatInteraction.presentation.state == .editing,
              let message, chatInteraction.chatLocation.threadMsgId != message.id,
              !Namespaces.Message.allEphemeral.contains(message.id.namespace), message.activeEphemeralReplacementMessage == nil,
              canEditMessage(message, chatInteraction: chatInteraction, context: context) else { return false }
        chatInteraction.beginEditingMessage(message)
        return true
    }

    private func forwardAction() -> Bool {
        guard chatInteraction.presentation.state != .selecting, let message,
              visibilityTitle == nil || (!sending && !isFailed), canForwardMessage(message, chatInteraction: chatInteraction) else { return false }
        chatInteraction.forwardMessagesObserved([message], analyticsContext: chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId), entry: .rowAction)
        return true
    }

    private func reactAction() -> Bool {
        guard let message, !ChatMessageEligibility.isUnsupported(message) else { return false }
        return ChatHistoryRowActions.performQuickReaction(for: message, entry: entry, interaction: chatInteraction)
    }

    var historyRowActions: ChatHistoryRowActions {
        ChatHistoryRowActions(
            stableId: stableId,
            timeDifference: context.timeDifference,
            isSelectable: isSelectable,
            sending: sending,
            isFailed: isFailed,
            resendFailed: { [weak self] id in
                guard let self else { return }
                ChatMessageResend.resendFailed(id, interaction: self.chatInteraction)
            },
            reply: { [weak self] in self?.replyAction() ?? false },
            edit: { [weak self] in self?.editAction() ?? false },
            forward: { [weak self] in self?.forwardAction() ?? false },
            react: { [weak self] in self?.reactAction() ?? false },
            menuItems: { [weak self] _, _ in
                guard let self, let message = self.message, !self.context.isFrozen else { return .single([]) }
                return chatMenuItems(for: message, entry: self.entry, textLayout: (self.menuTextLayout(), nil), chatInteraction: self.chatInteraction)
            },
            menuAdditionView: { [weak self] in self?.reactionMenu() ?? .single(nil) },
            menuSideView: { [weak self] in
                guard let self, let message = self.message else { return .single(nil) }
                return ChatHistoryRowActions.shortcutsMenu(for: message, interaction: self.chatInteraction)
            },
            menuPresentation: menuPresentation
        )
    }

    func perform(_ region: ChatLoomTextBubble.Region) -> Bool {
        switch region {
        case .share:
            if let source = chrome.source, let message {
                if message.id.peerId == repliesPeerId, let thread = message.replyAttribute?.threadMessageId {
                    chatInteraction.openReplyThread(thread, false, true, .comments(origin: source))
                } else {
                    chatInteraction.openInfo(source.peerId, true, source, nil)
                }
                return true
            }
            guard isSharable, let message else { return false }
            ChatHistoryRowActions.share(message, interaction: chatInteraction)
            return true
        case .verification:
            return openVerification()
        case .status:
            guard compactStatus != nil else { return false }
            openInfo()
            return true
        case .comments:
            guard let comments = chrome.comments else { return false }
            ChatCompactChrome.openComments(comments, interaction: chatInteraction)
            return true
        default:
            return false
        }
    }

    func revealRichTextSpoilers() {
        guard let id = message?.id, !chatInteraction.presentation.interfaceState.revealedSpoilers.contains(id) else { return }
        chatInteraction.update({ $0.updatedInterfaceState({ $0.withRevealedSpoiler(id) }) })
        ChatLoomDrawnRichTextRefresh.invalidate(self)
    }

    func activate(_ anchor: String, morph: @escaping () -> NSView? = { nil }) -> Bool {
        let parts = anchor.split(separator: ":")
        if parts.count == 3, parts[0] == "richtext", parts[1] == "details" || parts[1] == "quote", let index = Int(parts[2]), let message {
            chatInteraction.toggleDetails(DetailsMessageIndex(messageId: message.id, index: index))
            return true
        }
        if parts.count == 3, parts[0] == "richtext", let index = Int(parts[2]),
           ["media", "file", "finder", "save", "reveal", "transfer"].contains(parts[1]) {
            return ChatLoomDrawnRichText.activateMedia(index, action: String(parts[1]), in: self)
        }
        if parts.count == 3, parts[0] == "richtext", parts[1] == "button", let index = Int(parts[2]), let message, let richLayout, let richTheme {
            guard chatInteraction.mode != .preview else { return false }
            var content = ChatLoomDrawnRichTextContent(theme: richTheme, photo: .init(message: message, account: context.account, copyProtected: false),
                                                       hostsMedia: true, spoilersRevealed: chatInteraction.presentation.interfaceState.revealedSpoilers.contains(message.id))
            guard content.map(richLayout, at: .zero), content.buttons.indices.contains(index) else { return false }
            let attachment = content.buttons[index]
            guard attachment.isEnabled else { return true }
            let button = ReplyMarkupButton(title: attachment.labelString.string, titleWhenForwarded: nil, action: attachment.button.action, style: nil)
            chatInteraction.processRichTextButton(button, in: message)
            return true
        }
        if parts.count == 3, parts[0] == "richtext", parts[1] == "code", let index = Int(parts[2]) {
            return copyRichCode(index)
        }
        if anchor == "richtext:showMore" {
            return showMore()
        }
        if anchor.hasPrefix("webpage") {
            return ChatLoomDrawnRichActions.webpage(anchor, layout: webpageLayout, morph: morph)
        }
        return ChatCompactChrome.activateMarkup(anchor, markup: markup, message: message, interaction: chatInteraction) ?? false
    }

    private func copyRichCode(_ index: Int) -> Bool {
        guard mayItems, let message, let richLayout, let richTheme else { return false }
        var content = ChatLoomDrawnRichTextContent(theme: richTheme, photo: .init(message: message, account: context.account, copyProtected: false),
                                                   spoilersRevealed: chatInteraction.presentation.interfaceState.revealedSpoilers.contains(message.id))
        guard content.map(richLayout, at: .zero), content.codes.indices.contains(index) else { return false }
        copyToClipboard(content.codes[index])
        showModalText(for: context.window, text: localizedString("Share.Link.Copied"))
        return true
    }

    private func showMore() -> Bool {
        guard let message, showMoreLayout != nil else { return false }
        let messageId = message.id
        ChatLoomRichShowMore.setExpanded(messageId, true)
        if let full = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first?.fullInstantPage {
            expandRich(full)
            return true
        }
        guard ChatLoomDrawnRichTextShowMore.loading[messageId] == nil else { return true }
        let disposable = MetaDisposable()
        ChatLoomDrawnRichTextShowMore.loading[messageId] = disposable
        ChatLoomDrawnRichTextRefresh.invalidate(self)
        let finish: (RichTextMessageAttribute?) -> Void = { [weak self, weak disposable] attribute in
            guard let disposable, ChatLoomDrawnRichTextShowMore.loading[messageId] === disposable else { return }
            ChatLoomDrawnRichTextShowMore.loading[messageId] = nil
            guard let self else { return }
            guard let full = attribute?.fullInstantPage else {
                ChatLoomRichShowMore.setExpanded(messageId, false)
                ChatLoomDrawnRichTextRefresh.invalidate(self)
                return
            }
            self.expandRich(full)
        }
        disposable.set((context.engine.messages.requestFullRichText(id: messageId) |> deliverOnMainQueue).start(next: { attribute in
            finish(attribute)
        }, completed: {
            finish(nil)
        }))
        return true
    }

    private func expandRich(_ page: InstantPage) {
        richPage = isIncoming && !entry.additionalData.canHighlightLinks ? instantPageForSuspiciousSender(page) : page
        richShowsMore = false
        showMoreLayout = nil
        richLayout = nil
        if measuredWidth > 0 {
            measure(measuredWidth)
        }
        noteHeightOfRow(animated: true)
        ChatLoomDrawnRichTextRefresh.invalidate(self)
    }

    func toggleSelect() {
        guard isSelectable, let message else { return }
        chatInteraction.withToggledSelectedMessage { $0.withToggledSelectedMessage(message.id) }
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect {
        if rowWidth != measuredWidth || measuredSelecting != selecting {
            measure(rowWidth)
        }
        return geometry?.bubbleFrame ?? .zero
    }

    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatHistoryTextRowLayout? {
        if isList, width.isFinite, width > 0, measuredWidth == width, measuredSelecting != selecting {
            measure(width)
        }
        guard width.isFinite, width > 0, oldWidth == width, measuredWidth == width, let geometry, dateText == nil || date != nil,
              !chatInteraction.isMemberTagPreview,
              let madeBackdrop = isList ? ChatLoomBubbleBackdrop.list(width: width, height: geometry.height)
                : ChatLoomBubbleBackdrop.make(mask: mask.0, insets: mask.1, frame: geometry.bubbleFrame, incoming: isIncoming, presentation: presentation),
              let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: !isList && !isIncoming, interaction: chatInteraction, presentation: presentation) else { return nil }
        var backdrop = outgoingFill.apply(madeBackdrop)
        var families: ChatLoomBubbleFamilies = []
        if textLayout == nil, richPage == nil {
            if let body {
                if preparedFamilies?.body !== body { preparedFamilies = (body, bodyFamilies(body.host)) }
                guard let used = preparedFamilies?.families else { return nil }
                families = used
            } else if !hasNoBody {
                return nil
            }
        }
        let fillMode = outgoingFill.mode
        if outgoingFill.isGradient { families.insert(.gradient) }
        let content = geometry.contentFrame
        let stamp = geometry.stampFrame
        let origin = CGPoint(x: content.minX + textOffset, y: content.minY + (webpageAbove ? (webpageLayout?.size.height ?? 0) + ChatCompactRowGeometry.webpageInset - 1 : 0))
        var extras = ChatLoomTextBubble.Extras()
        let bodyText: ChatLoomTextBubble.Text?
        if richPage != nil {
            guard let richLayout, let richTheme, let message else { return nil }
            let richOrigin = CGPoint(x: content.minX, y: content.minY + (richStreaming ? 2 : 0))
            var drawn = ChatLoomDrawnChrome(rowItem: self, rowContext: context, width: width, textOffset: textOffset, backdrop: backdrop, content: content, stamp: stamp,
                                            time: nil, edit: nil, state: nil, read: nil, fillMode: fillMode, families: .richDocument)
            var rich = ChatLoomDrawnRichTextContent(theme: richTheme, item: self,
                                                    photo: .init(message: message, account: context.account, copyProtected: message.isCopyProtected(cachedData: chatInteraction.presentation.cachedData)),
                                                    hostsMedia: true, clip: richBleedClip(bubble: geometry.bubbleFrame),
                                                    spoilersRevealed: chatInteraction.presentation.interfaceState.revealedSpoilers.contains(message.id))
            guard rich.map(richLayout, at: richOrigin), rich.hasText else { return nil }
            let unsupported = richLayout.items.compactMap { item -> InstantPageV2UnsupportedItem? in
                if case let .unsupported(unsupported) = item { return unsupported }
                return nil
            }
            if !unsupported.isEmpty, !isList {
                guard let cut = ChatLoomDrawnRichText.cutMask(mask, bands: unsupported.map { $0.layout.cleanTearRect(in: $0.frame) }, incoming: isIncoming,
                                                              bubble: geometry.bubbleFrame, richTop: richOrigin.y) else { return nil }
                backdrop = ChatLoomDrawnRichText.cutBackdrop(backdrop, mask: cut)
                guard ChatLoomDrawnRichText.panels(unsupported, context: context, origin: richOrigin, chrome: &drawn) else { return nil }
            }
            drawn.anchor("richtext", CGRect(origin: richOrigin, size: richLayout.contentSize))
            var richBody: ChatLoomTextBubble.Text?
            var animated: [String: ChatLoomDrawnRichTextReveal.Track] = [:]
            var pieces = rich.pieces
            for id in rich.thinking { animated[id] = .init(keyframes: [], thinking: true) }
            if isRevealAnimationActive || ChatLoomDrawnRichTextReveal.isActive(self) {
                if let plan = ChatLoomDrawnRichTextReveal.plan(self, pieces: rich.pieces) {
                    pieces = plan.pieces
                    for (id, keyframes) in plan.keyframes {
                        animated[id] = .init(keyframes: keyframes, thinking: rich.thinking.contains(id))
                    }
                }
            } else {
                ChatLoomDrawnRichTextReveal.end(self)
            }
            if pieces.contains(where: { if case let .text(_, _, id) = $0 { return animated[id] != nil }; return false }) {
                guard let blank = ChatLoomDrawnRichTextReveal.blank() else { return nil }
                richBody = drawn.body(blank, at: richOrigin, drawingSize: CGSize(width: 1, height: 1))
                guard richBody != nil else { return nil }
            }
            richBlocksNext = [:]
            for piece in pieces {
                if case let .text(entry, point, id) = piece, let track = animated[id] {
                    guard ChatLoomDrawnRichText.placeAnimated(entry, point: point, id: id, track: track, chrome: &drawn) else { return nil }
                    continue
                }
                guard ChatLoomDrawnRichText.place(piece, body: &richBody, chrome: &drawn) else { return nil }
            }
            richBlocks = richBlocksNext
            if let more = showMoreLayout {
                let point = CGPoint(x: content.minX, y: richOrigin.y + richLayout.contentSize.height + ChatLoomDrawnRichText.showMoreTopInset)
                guard let frame = drawn.add("rtmore", ChatLoomDrawnPoll.plainCopy(more), at: point) else { return nil }
                if ChatLoomDrawnRichTextShowMore.loading[message.id] != nil, let shimmer = ChatLoomDrawnPoll.shimmer("rtmoreShimmer", layout: more, at: point) {
                    guard drawn.element(shimmer) else { return nil }
                }
                drawn.anchor("richtext:showMore", frame)
            }
            if let top = richTrailingTextTop, let body {
                let point = CGPoint(x: content.minX, y: richOrigin.y + top)
                guard ChatLoomTextBubble.valid(CGRect(origin: point, size: body.host.size)), let used = bodyFamilies(body.host) else { return nil }
                families.formUnion(used)
                drawn.extras.parts.append(ChatLoomTextBubble.Part(suffix: "tx", text: ChatLoomTextBubble.Text(body, drawingSize: body.host.size, origin: point)))
            }
            if richBody == nil, let blank = ChatLoomDrawnRichTextReveal.blank() {
                richBody = drawn.body(blank, at: richOrigin, drawingSize: CGSize(width: 1, height: 1))
            }
            guard let richBody else { return nil }
            bodyText = richBody
            extras.rich += drawn.extras.rich
            extras.anchors += drawn.extras.anchors
            extras.parts += drawn.extras.parts
            extras.marks += drawn.extras.marks
            extras.regions += drawn.extras.regions
            extras.texts += drawn.extras.texts
            families.formUnion(drawn.families)
        } else if let textLayout {
            guard var blocks = ChatLoomDrawnHostText.bodyBlocks(textLayout, thinking: isThinking, streaming: streamWindow != nil) else { return nil }
            if let streamWindow {
                let reveals = ChatCompactStreamReveal.blocks(streamWindow, ranges: textLayout.blockRanges, at: CACurrentMediaTime())
                for index in blocks.indices where reveals.indices.contains(index) {
                    blocks[index].fold.reveal = reveals[index]
                }
            }
            guard let first = blocks.first, let used = ChatLoomDrawnHostText.bodyFamilies(blocks, ChatLoomTextBubble.textFamilies) else { return nil }
            families.formUnion(used)
            bodyText = ChatLoomTextBubble.Text(first.text, drawingSize: first.text.layoutSize, origin: origin.offsetBy(dx: 0, dy: first.y), fold: first.fold)
            extras.typingDots = ChatLoomDrawnTypingDots.placement(textLayout, origin: origin)
            for next in blocks.dropFirst() {
                let point = CGPoint(x: origin.x, y: origin.y + next.y)
                guard ChatLoomTextBubble.valid(CGRect(origin: point, size: next.fold.size)) else { return nil }
                extras.parts.append(ChatLoomTextBubble.Part(suffix: "t\(next.fold.index)",
                                                            text: ChatLoomTextBubble.Text(next.text, drawingSize: next.text.layoutSize, origin: point, fold: next.fold)))
            }
        } else if let body {
            bodyText = ChatLoomTextBubble.Text(body, drawingSize: body.host.size, origin: origin)
        } else if hasNoBody {
            bodyText = nil
        } else {
            return nil
        }
        let bodyFrame = bodyText.map { CGRect(origin: $0.origin, size: $0.drawingSize) } ?? CGRect(origin: origin, size: .zero)
        guard bodyText == nil || ChatLoomTextBubble.valid(bodyFrame), let right = geometry.rightFrames ?? (typingDraft ? ChatCompactRowGeometry.RightFrames(width: 0) : nil), date == nil || right.date != nil else { return nil }
        let timeFrame = right.date?.offsetBy(dx: stamp.minX, dy: stamp.minY)
        guard timeFrame.map({ ChatLoomTextBubble.valid($0) }) ?? true else { return nil }
        func check(_ image: CGImage?, _ rect: CGRect?) -> ChatLoomTextBubble.Check? {
            guard let image, let rect else { return nil }
            return ChatLoomTextBubble.Check(image: image, frame: rect.offsetBy(dx: stamp.minX, dy: stamp.minY))
        }
        let state = check(right.state == nil ? nil : stateIcon, right.state)
        let read = check(right.read == nil ? nil : readIcon, right.read)
        guard state.map({ ChatLoomTextBubble.valid($0.frame) }) ?? true, read.map({ ChatLoomTextBubble.valid($0.frame) }) ?? true else { return nil }
        let slots = ChatLoomDrawnRowChrome.Slots(sending: right.sending?.offsetBy(dx: stamp.minX, dy: stamp.minY), failed: right.failed?.offsetBy(dx: stamp.minX, dy: stamp.minY))
        guard var chrome = ChatLoomDrawnRowChrome.plain(.init(account: context.account, shift: 0, stamp: stamp, slots: slots, secret: chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat,
                                                              clock: slots.sending == nil ? nil : ChatLoomDrawnRowChrome.clockIcons(presentation, bubbled: !isList, incoming: isIncoming),
                                                              failed: slots.failed == nil ? nil : presentation.icons.sentFailed)) else { return nil }
        if let visibilityBadge, let frame = geometry.visibilityBadgeFrame {
            visibilityBadge.add(frame: frame, to: &chrome)
        }
        if ChatCompactChrome.fillsPhoto(chatInteraction), !isList, isIncoming, self.chrome.avatarInset > 0, let peer = self.chrome.peer {
            let rect = ChatRowGeometry.avatarFrame(leftInset: leftInset, rowHeight: geometry.height, isBubbled: true)
            guard ChatCompactChrome.addFilledAvatar(.init(peer: peer, message: message, frame: rect), to: &chrome) else { return nil }
        }
        if let effect = historyMessageEffect, let slot = right.effect {
            let rect = slot.offsetBy(dx: stamp.minX, dy: stamp.minY)
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            if !chrome.addEffectBadge(effect, row: self, frame: rect) {
                let layout = TextViewLayout(.initialize(string: effect.emoticon, font: .normal(10)))
                layout.measure(width: .greatestFiniteMagnitude)
                let box = rect.offsetBy(dx: -1, dy: 0)
                let inner = CGRect(origin: .zero, size: box.size).focus(layout.layoutSize)
                let origin = CGPoint(x: box.minX + inner.minX, y: box.minY + inner.minY)
                chrome.parts.append(.init(suffix: "ce", text: .init(layout, drawingSize: layout.layoutSize, origin: origin)))
            }
            chrome.regions.append((.effect, rect))
            chrome.families.insert(.effects)
        }
        if isList {
            chrome.families.insert(.listMode)
            if (listHeader != nil && !chatInteraction.assistantLayout) || verifyCodeAvatar {
                addListAvatar(to: &chrome)
            }
            if listHeader != nil || verifyCodeAvatar {
                families.insert(.groups)
            }
        }
        if isSharable || self.chrome.source != nil {
            guard let share = ChatCompactChrome.shareButton(bubble: geometry.bubbleFrame, stamp: stamp, presentation: presentation, scale: presentation.scaleFactor, listWidth: isList ? width : nil, source: self.chrome.source != nil) else { return nil }
            chrome.share = share
            chrome.regions.append((.share, share.frame))
            chrome.families.insert(.share)
        }
        if let original {
            let rect = CGRect(origin: CGPoint(x: content.minX, y: content.maxY - original.size.height), size: original.size)
            guard addOriginal(original, frame: rect, families: &families, extras: &extras, chrome: &chrome) else { return nil }
        }
        if let webpageLayout, let message, let rect = webpageFrame(content: content) {
            let empty = ChatLoomDrawnChrome(rowItem: self, rowContext: context, width: width, textOffset: textOffset, backdrop: backdrop, content: content, stamp: stamp,
                                            time: nil, edit: nil, state: nil, read: nil, fillMode: fillMode, families: [])
            var drawn = empty
            if !ChatLoomDrawnWebpage.add(webpageLayout, frame: rect, message: message, host: self, scale: presentation.scaleFactor, to: &drawn) {
                drawn = empty
                if !ChatLoomDrawnWebpage.add(webpageLayout, frame: rect, message: message, host: self, scale: presentation.scaleFactor, drawsPattern: false, to: &drawn) {
                    drawn = empty
                }
            }
            extras.rich += drawn.extras.rich
            extras.anchors += drawn.extras.anchors
            extras.parts += drawn.extras.parts
            extras.marks += drawn.extras.marks
            extras.regions += drawn.extras.regions
            families.formUnion(drawn.families)
            families.insert(.webpage)
        }
        if let factCheckLayout {
            let rect = CGRect(origin: CGPoint(x: content.minX, y: content.maxY + ChatCompactRowGeometry.factCheckInset), size: factCheckLayout.size)
            guard ChatLoomDrawnRowChrome.addFactCheck(factCheckLayout, frame: rect, scale: presentation.scaleFactor, into: &chrome) else { return nil }
            chrome.families.insert(.factCheck)
        }
        if let comments = self.chrome.comments {
            if isList {
                guard let frame = listCommentsFrame, chrome.addComments(comments.drawn(bubbleMode: false), frame: frame) else { return nil }
            } else {
                guard chrome.addComments(comments.drawn(bubbleMode: true), bubble: geometry.bubbleFrame, incoming: isIncoming) else { return nil }
            }
        }
        if message?.forwardInfo?.psaType != nil, isList || compactForward?.source.psa == true {
            let icon = presentation.chat.channelInfoPromo(isIncoming, !isList, icons: theme.icons)
            let point: CGPoint
            if let compactForward {
                point = CGPoint(x: geometry.bubbleFrame.width - 20, y: compactForward.origin(authorHeight: self.chrome.header?.height, bubble: geometry.bubbleFrame, incoming: isIncoming).y)
            } else if let listAuthor, let listHeader {
                point = CGPoint(x: content.minX - self.chrome.insets.forwardInset + listHeader.verificationInset + listAuthor.layoutSize.width, y: ChatCompactRowGeometry.listTopOffset - 6)
            } else {
                point = .zero
            }
            let rect = CGRect(origin: point, size: icon.backingSize)
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            chrome.under.append(ChatLoomTextBubble.Check(image: icon, frame: rect))
            chrome.regions.append((.psa, rect))
            chrome.families.insert(.psa)
        }
        if isList, message?.forwardInfo != nil { families.insert(.headers) }
        if isList, let listHeader, let listAuthor {
            guard addListHeader(listHeader, author: listAuthor, content: content, to: &chrome) else { return nil }
        }
        if let compactForward, let message, isList {
            compactForward.append(message: message, authorHeight: self.chrome.header?.height ?? listAuthor?.layoutSize.height,
                                  bubble: geometry.bubbleFrame, rowHeight: geometry.height, incoming: isIncoming, suffix: "cf", to: &chrome)
        }
        var editText: ChatLoomTextBubble.Text?
        if let edit {
            guard let placed = ChatCompactChrome.addEdit(edit, stamp: stamp) else { return nil }
            editText = placed
        }
        if let peer = self.chrome.header?.verification, let rect = self.chrome.header?.verificationFrame(content: content) {
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            let color = ChatAuthorVerification.color(incoming: isIncoming, bubbled: isBubbled, presentation: presentation)
            chrome.addVerification(peer, message: message, color: color, frame: rect)
            chrome.regions.append((.verification, rect))
            chrome.families.insert(.authorStatus)
        }
        if let header = measuredHeader, let status = header.status,
           let rect = header.statusFrame(nameOrigin: CGPoint(x: content.minX + header.verificationInset, y: ChatCompactRowGeometry.topOffset - 1), author: header.author) {
            guard Self.addStatus(status, frame: rect, message: message, to: &chrome) else { return nil }
        }
        families.formUnion(chrome.families)
        if isLoadingStory {
            guard addLoadingStoryPlaceholder(frame: CGRect(origin: origin, size: geometry.contentSize), extras: &extras) else { return nil }
        } else if let shimmerMask, let mask = ChatLoomDrawnPoll.flippedBlock(shimmerMask) {
            let frame = CGRect(origin: origin, size: mask.backingSize).offsetBy(dx: -5, dy: -1)
            extras.shimmer = .init(image: mask, frame: frame)
        }
        extras.regions += chrome.regions
        if let pin {
            let rect = pin.frame.offsetBy(dx: stamp.minX, dy: stamp.minY)
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            extras.marks.append(ChatLoomTextBubble.Check(image: pin.icon, frame: rect))
            families.insert(.status)
        }
        if let paid {
            guard ChatCompactChrome.addPaid(paid, stamp: stamp, families: &families, to: &extras) else { return nil }
        }
        if let header = measuredHeader {
            guard ChatCompactChrome.addHeader(header, frame: geometry.bubbleFrame, content: content,
                                              badgeRegion: header.badge != nil && chatInteraction.peer is TelegramChannel,
                                              families: &families, to: &extras) else { return nil }
            families.insert(.groups)
        } else {
            families.formUnion(ChatCompactChrome.families(self.chrome.chat))
        }
        if !isList, let compactForward, let message {
            guard compactForward.append(message: message, authorHeight: self.chrome.header?.height, bubble: geometry.bubbleFrame, incoming: isIncoming,
                                        families: &families, extras: &extras, chrome: &chrome) else { return nil }
        }
        if legacyPhoto { families.insert(.groups) }
        if let channel = self.chrome.channel {
            guard ChatCompactChrome.addChannel(channel, stamp: stamp.offsetBy(dx: pinLead, dy: 0), families: &families, to: &extras) else { return nil }
        }
        if let reactions = reactionsLayout {
            families.insert(.reactions)
            var rect = CGRect(x: content.minX, y: content.maxY + ChatCompactRowGeometry.reactionsInset, width: reactions.size.width, height: reactions.size.height)
            if let factCheckLayout { rect.origin.y += factCheckLayout.size.height + ChatCompactRowGeometry.factCheckInset }
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            extras.reactions = rect
            extras.regions.append((.reactions, rect))
        }
        if let richBody, families.contains(.richText) {
            let runs = richBody.runs(origin: bodyFrame.origin)
            extras.textRuns += runs
            extras.regions += runs.map { (region: $0.region, frame: $0.frame) }
        }
        if self.chrome.markup != nil {
            guard let markup else { return nil }
            if isList {
                let origin = CGPoint(x: geometry.contentFrame.minX, y: geometry.contentFrame.maxY + ChatHistoryMetrics.defaultContentInnerInset)
                guard ChatCompactChrome.addMarkup(markup, origin: origin, outer: .cornerRadius, families: &families, extras: &extras) else { return nil }
            } else {
                guard ChatCompactChrome.addMarkup(markup, frame: geometry.bubbleFrame, isIncoming: isIncoming, families: &families, extras: &extras) else { return nil }
            }
        }
        if richBody == nil, richPage == nil, families.contains(.richText), let bodyText {
            let runs = ([("t", bodyText)] + extras.parts.map { ($0.suffix, $0.text) }).flatMap {
                ChatLoomDrawnHostText.runs(part: $0.0, layout: $0.1.layout, origin: $0.1.origin, fold: $0.1.fold)
            }
            extras.textRuns = runs
            extras.regions += runs.map { (region: $0.region, frame: $0.frame) }
        }
        var hidesBody = false
        if let status = thinkingStatus {
            guard ChatCompactThinkingLine.add(stableId, status: status, font: thinkingFont, color: presentation.colors.grayText, origin: bodyFrame.origin,
                                              families: &families, extras: &extras) else { return nil }
            hidesBody = true
        } else if chatInteraction.assistantLayout {
            ChatCompactThinkingLine.end(stableId)
        }
        return ChatHistoryTextRowLayout(backdrop: backdrop, body: bodyText,
                                        time: date.flatMap { date in timeFrame.map { .init(date, drawingSize: date.host.size, origin: $0.origin) } }, edit: editText, state: state, read: read,
                                        stamp: stamp, fillMode: fillMode, extras: extras, families: families, chrome: chrome, isList: isList, hidesBody: hidesBody)
    }

    private var thinkingStatus: String? {
        guard isThinking, Thread.isMainThread, let status = chatInteraction.mode.customChatContents?.thinkingStatus, !status.isEmpty else { return nil }
        return status
    }

    private var thinkingFont: NSFont {
        (text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil) ?? .italic(presentation.fontSize)
    }

    func thinkingTick() -> String? {
        thinkingStatus.map { ChatCompactThinkingLine.tick(stableId, status: $0) }
    }

    private func addOriginal(_ layout: WPArticleLayout, frame: CGRect, families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras,
                             chrome: inout ChatLoomDrawnRowChrome) -> Bool {
        guard ChatLoomTextBubble.valid(frame), let text = layout.textLayout, let used = ChatLoomTextBubble.textFamilies(text) else { return false }
        let activity = layout.presentation.activity
        guard let bar = ChatLoomReplyBar.image(colors: activity, size: NSMakeSize(3, frame.height), scale: presentation.scaleFactor) else { return false }
        extras.boxes.append(ChatLoomTextBubble.Box(frame: frame, color: activity.main.withAlphaComponent(0.1), radius: .cornerRadius,
                                                   bar: ChatLoomTextBubble.Check(image: bar, frame: CGRect(x: 0, y: 0, width: 3, height: frame.height))))
        let origin = CGPoint(x: frame.minX + layout.contentRect.minX, y: frame.minY + layout.contentRect.minY + ChatLoomDrawnWebpage.textY(layout))
        guard ChatLoomTextBubble.valid(CGRect(origin: origin, size: text.layoutSize)) else { return false }
        chrome.families.formUnion(used)
        chrome.parts.append(ChatLoomTextBubble.Part(suffix: "wpt", text: ChatLoomTextBubble.Text(text, drawingSize: text.layoutSize, origin: origin)))
        families.insert(.webpage)
        return true
    }

    static func addStatus(_ status: ChatCompactChrome.Header.Status, frame: CGRect, message: Message?, to chrome: inout ChatLoomDrawnRowChrome) -> Bool {
        guard ChatLoomTextBubble.valid(frame) else { return false }
        if let image = status.image {
            var rect = CGRect(origin: .zero, size: frame.size).focus(image.backingSize)
            rect.origin.x = 0
            chrome.marks.append(ChatLoomTextBubble.Check(image: image, frame: rect.offsetBy(dx: frame.minX, dy: frame.minY)))
        } else if let fileId = status.peer.emojiStatus?.fileId {
            let file = ChatLoomDrawnRowChrome.statusFile(fileId, message: message)
            chrome.badges.append(.init(region: .status, frame: frame, artwork: .status(fileId: fileId, file: file, color: status.color)))
        }
        chrome.regions.append((.status, frame))
        chrome.families.insert(.authorStatus)
        return true
    }

    var compactStatus: ChatCompactChrome.Header.Status? { (chrome.header ?? listHeader)?.status }

    private var isThreadRoot: Bool { message.map { ChatCompactChrome.isThreadRoot($0, interaction: chatInteraction) } ?? false }

    private var verifyCodeAvatar: Bool { message?.id.peerId == verifyCodePeerId }

    private var legacyPhoto: Bool {
        guard let message else { return false }
        if verifyCodeAvatar { return true }
        if isList { return false }
        let context = chatInteraction.interactionContext
        return message.id.peerId == repliesPeerId && message.author?.id != context.peerId
    }

    private func addListAvatar(to chrome: inout ChatLoomDrawnRowChrome) {
        guard let peer = self.chrome.peer else { return }
        let rect = ChatRowGeometry.avatarFrame(leftInset: leftInset, rowHeight: 0, isBubbled: false)
        if ChatCompactChrome.hostsListAvatar(peer, hasStories: entry.additionalData.authorStoryStats != nil) {
            chrome.media.append(.init(kind: "avatar", frame: rect))
        } else {
            chrome.avatars.append(.init(peer: peer, message: message, name: ChatLoomDrawnChromeAvatars.name(peer, message: message), frame: rect, border: 0, borderColor: nil))
        }
        chrome.regions.append((.avatar, rect))
        chrome.families.insert(.avatars)
    }

    private func addListHeader(_ header: ChatCompactChrome.Header, author: ChatHostSelectableText, content: CGRect, to chrome: inout ChatLoomDrawnRowChrome) -> Bool {
        func add(_ suffix: String, _ text: ChatHostSelectableText, _ origin: CGPoint) -> CGRect? {
            guard let used = ChatLoomTextBubble.textFamilies(text) else { return nil }
            let rect = CGRect(origin: origin, size: text.layoutSize)
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            chrome.families.formUnion(used)
            chrome.parts.append(ChatLoomTextBubble.Part(suffix: suffix, text: ChatLoomTextBubble.Text(text, drawingSize: text.layoutSize, origin: origin)))
            return rect
        }
        let name = CGPoint(x: content.minX - self.chrome.insets.forwardInset + header.verificationInset, y: ChatCompactRowGeometry.listTopOffset)
        guard let nameFrame = add("ln", author, name) else { return false }
        if let peer = header.verification, let size = PremiumStatusControl.controlSize(peer, false, left: true) {
            let rect = ChatAuthorVerification.frame(nameOrigin: name, nameHeight: author.layoutSize.height, size: size)
            guard ChatLoomTextBubble.valid(rect) else { return false }
            let color = ChatAuthorVerification.color(incoming: isIncoming, bubbled: isBubbled, presentation: presentation)
            chrome.addVerification(peer, message: message, color: color, frame: rect)
            chrome.regions.append((.verification, rect))
            chrome.families.insert(.authorStatus)
        }
        if let status = header.status, let rect = header.statusFrame(nameOrigin: name, author: author) {
            guard Self.addStatus(status, frame: rect, message: message, to: &chrome) else { return false }
        }
        chrome.regions.append((.senderName, nameFrame))
        if let boost = header.boost {
            var boostMarks: [ChatLoomTextBubble.Check] = []
            guard ChatCompactChrome.placeBoost(boost, at: CGPoint(x: name.x + author.layoutSize.width + max(0, header.statusWidth - 2), y: ChatCompactRowGeometry.listTopOffset + 1),
                                               marks: &boostMarks, add: { add("lbb", $0, $1) }) else { return false }
            chrome.marks += boostMarks
        }
        if let badge = header.badge {
            let origin = CGPoint(x: name.x + author.layoutSize.width + ChatRowGeometry.listAdminBadgeSpacing(statusWidth: header.statusWidth) + header.boostWidth, y: ChatCompactRowGeometry.listTopOffset + 1)
            if let color = header.badgeBox {
                let padding = ChatRowGeometry.adminBadgePadding
                let rect = CGRect(x: origin.x - padding.left, y: origin.y - padding.top, width: badge.layoutSize.width + padding.left + padding.right,
                                  height: badge.layoutSize.height + padding.top + padding.bottom)
                guard ChatLoomTextBubble.valid(rect) else { return false }
                chrome.boxes.append(ChatLoomTextBubble.Box(frame: rect, color: color.withAlphaComponent(0.2), radius: rect.height / 2, bar: nil))
            }
            guard let badgeFrame = add("lb", badge, origin) else { return false }
            if chatInteraction.peer is TelegramChannel { chrome.regions.append((.adminBadge, badgeFrame)) }
        }
        return true
    }

    override var accessibilityHasContent: Bool { message != nil }

    private func accessibility(details: Bool) -> ChatMessageAccessibility? {
        guard let message else { return nil }
        let incoming = message.effectivelyIncoming(context.peerId)
        let kind = ChatMessageAccessibility.kind(for: message)
        let forward = ChatCompactForward.accessibility(message, accountPeerId: context.peerId)
        guard details else {
            return ChatMessageAccessibility(kind: kind, isIncoming: incoming, authorName: message.author?.displayTitle, announceAuthor: false, caption: nil, date: "", status: .none, forward: forward)
        }
        let status: ChatMessageAccessibility.Status = incoming ? .none : isFailed ? .failed : sending ? .sending : .sent(read: isRead, played: nil)
        let date = ChatMessageAccessibility.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp)))
        let selected = chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(message.id) }
        return ChatMessageAccessibility(kind: kind, isIncoming: incoming, authorName: message.author?.displayTitle, announceAuthor: false,
                                        caption: ChatMessageAccessibility.caption(for: message, kind: kind), date: date, status: status, forward: forward, isSelected: selected)
    }

    override var accessibilityLabel: String? { isLoadingStory ? L.messages.replyLoadingLoading : accessibility(details: false)?.label }
    override var accessibilityValue: String? {
        guard let value = accessibility(details: true)?.value else { return nil }
        return ([value] + [visibilityTitle, chrome.channel?.viewsTooltip].compactMap { $0 }).joined(separator: "\n")
    }

    override var accessibilityHelp: String? {
        guard let message else { return nil }
        return ChatMessageAccessibility(kind: ChatMessageAccessibility.kind(for: message), isIncoming: true, authorName: nil, announceAuthor: false,
                                        caption: nil, date: "", status: .none, isSelected: chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(message.id) }).help
    }

    override func accessibilityPerformPress() -> Bool {
        guard chatInteraction.presentation.selectionState != nil, isSelectable else { return false }
        toggleSelect()
        return true
    }

    override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        guard let message, chatInteraction.presentation.selectionState == nil else { return nil }
        guard ChatCompactVisibilityBadge.allowsReply(message, accountPeerId: context.peerId) else { return [] }
        guard chatInteraction.presentation.canReplyInRestrictedMode, !chatInteraction.isLogInteraction else { return [] }
        return [NSAccessibilityCustomAction(name: L.voiceOver.messageContextReply, handler: { [weak self] in
            self?.replyAction() ?? false
        })]
    }
}

extension ChatCompactChrome.Header {
    func truncatedAuthor(width: CGFloat) -> ChatHostSelectableText {
        let width = max(1, width)
        guard author.layoutSize.width > width else { return author }
        let layout = TextViewLayout(author.attributedString, maximumNumberOfLines: 1, truncationType: .end)
        layout.measure(width: width)
        guard let host = ChatLoomTextBubble.hostLayout(layout, drawingSize: layout.layoutSize, paletteIdentity: 0, families: .links, links: []) else { return author }
        return ChatHostSelectableText(host: host, string: author.attributedString, interactions: author.interactions, mayItems: false)
    }
}

extension ChatCompactChrome {
    static func botPrefix(_ message: Message) -> String {
        guard let attribute = message.inlineBotAttribute, let botId = attribute.peerId, let bot = message.peers[botId] else { return "" }
        return "\(attribute.title ?? bot.displayTitle), "
    }

    static func listHeader(_ message: Message, peer: Peer, itemType: ChatItemType, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                           isIncoming: Bool, psa: Bool = false) -> Header? {
        let context = interaction.interactionContext
        let hidden = peer.id.id._internalGetInt64Value() == 0
        guard !interaction.assistantLayout || interaction.mode.customChatContents?.showsAuthor(message) == true, !peer.displayTitle.isEmpty else { return nil }
        let rank: String?
        let rankType: AdminBadgeType
        switch itemType {
        case let .Full(r, t, _):
            rank = r
            rankType = t
        case .Short:
            return nil
        }
        let chatTheme = presentation.chat
        let nameColor: NSColor
        if presentation.colors.parent.isMonochrome {
            nameColor = chatTheme.textColor(isIncoming, false)
        } else if psa {
            nameColor = presentation.colors.greenUI
        } else if let custom = peer.namePeerColor {
            nameColor = context.peerNameColors.get(custom).main
        } else {
            nameColor = chatTheme.linkColor(isIncoming, false)
        }
        let cache = interaction.compactListHeaders
        let via = psa ? nil : viaBot(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: true)
        let author: ChatHostSelectableText
        if hidden || via != nil {
            let name = NSMutableAttributedString()
            let range = name.append(string: peer.displayTitle, color: nameColor, font: .medium(.text))
            if !hidden {
                name.addAttribute(.link, value: ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: peer.isChannel, postId: nil, callback: interaction.openInfo), range: range)
            }
            if let via {
                _ = name.append(string: " ")
                name.append(via)
            }
            guard let text = line(name, interactions: LinkHooks.shared.globalLinkExecutor()) else { return nil }
            author = text
        } else {
            guard let authorLine = cache.line(.init(peerId: peer.id, text: peer.displayTitle, color: nameColor, font: .medium(.text), openChat: peer.isChannel), make: {
                let name = NSMutableAttributedString()
                let range = name.append(string: peer.displayTitle, color: nameColor, font: .medium(.text))
                name.addAttribute(.link, value: ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: peer.isChannel, postId: nil, callback: { [weak interaction] peerId, toChat, postId, action in
                    interaction?.openInfo(peerId, toChat, postId, action)
                }), range: range)
                return name
            }) else { return nil }
            author = ChatHostSelectableText(host: authorLine.host, string: authorLine.string, interactions: LinkHooks.shared.globalLinkExecutor(), mayItems: false)
        }
        var badge: ChatHostSelectableText?
        var badgeBox: NSColor?
        if let rank {
            let color: NSColor
            switch rankType {
            case .owner: color = premiumGradient[1]
            case .admin: color = presentation.colors.greenUI
            case .none: color = presentation.colors.grayText
            }
            guard let rankLine = cache.line(.init(peerId: nil, text: " " + rank, color: color, font: .normal(.short), openChat: false), make: {
                .initialize(string: " " + rank, color: color, font: .normal(.short))
            }) else { return nil }
            badge = ChatHostSelectableText(host: rankLine.host, string: rankLine.string, interactions: TextViewInteractions(), mayItems: false)
            badgeBox = rankType != .none ? color : nil
        }
        guard let boost = boostBadge(message, color: nameColor) else { return nil }
        return Header(author: author, badge: badge, badgeBox: badgeBox, verification: ChatAuthorVerification.peer(author: peer, chatId: message.id.peerId, displaysAuthor: true),
                      status: authorStatus(peer, message: message, color: nameColor), boost: boost)
    }

    static func addHeader(_ header: Header, frame: CGRect, content: CGRect, badgeRegion: Bool, families: inout ChatLoomBubbleFamilies,
                          to extras: inout ChatLoomTextBubble.Extras) -> Bool {
        let available = frame.maxX - ChatCompactRowGeometry.bubbleInset - content.minX
        let header = available > 0 && frame.width > 0 ? header.measured(blockWidth: available) : header
        func add(_ suffix: String, _ text: ChatHostSelectableText, at origin: CGPoint) -> CGRect? {
            guard let used = ChatLoomTextBubble.textFamilies(text) else { return nil }
            let rect = CGRect(origin: origin, size: text.layoutSize)
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            families.formUnion(used)
            extras.parts.append(ChatLoomTextBubble.Part(suffix: suffix, text: ChatLoomTextBubble.Text(text, drawingSize: text.layoutSize, origin: origin)))
            return rect
        }
        let y = ChatCompactRowGeometry.topOffset - 1
        if header.author.layoutSize.width > 0 {
            guard let nameFrame = add("n", header.author, at: CGPoint(x: content.minX + header.verificationInset, y: y)) else { return false }
            extras.regions.append((.senderName, nameFrame))
        }
        var boostMarks: [ChatLoomTextBubble.Check] = []
        guard let boostWidth = ChatCompactChrome.addBoost(header, right: frame.maxX - ChatCompactRowGeometry.bubbleInset, y: y, marks: &boostMarks, add: { add("bb", $0, at: $1) }) else { return false }
        extras.marks += boostMarks
        if let badge = header.badge {
            let origin = CGPoint(x: frame.maxX - ChatCompactRowGeometry.bubbleInset - badge.layoutSize.width - boostWidth, y: y)
            if let color = header.badgeBox {
                let padding = ChatRowGeometry.adminBadgePadding
                let rect = CGRect(x: origin.x - padding.left, y: origin.y - padding.top, width: badge.layoutSize.width + padding.left + padding.right,
                                  height: badge.layoutSize.height + padding.top + padding.bottom)
                guard ChatLoomTextBubble.valid(rect) else { return false }
                extras.boxes.append(ChatLoomTextBubble.Box(frame: rect, color: color.withAlphaComponent(0.2), radius: rect.height / 2, bar: nil))
            }
            guard let badgeFrame = add("b", badge, at: origin) else { return false }
            if badgeRegion { extras.regions.append((.adminBadge, badgeFrame)) }
        }
        return true
    }
}

extension ChatCompactTextItem: ChatLoomWebpageHost {}

extension ChatCompactTextItem: ChatLoomRichRevealHost {
    var isStreaming: Bool { richStreaming }

    var isRevealAnimationActive: Bool {
        richStreaming || instantPageStreamRevealCursors.with { $0[stableId] != nil }
    }

    fileprivate var resolvedRevealProgress: RichDraftRevealProgress? {
        if let progress = revealProgress ?? instantPageStreamRevealCursors.with({ $0[stableId] }) {
            return progress
        }
        return richStreaming ? RichDraftRevealProgress.initial(richCostMap) : nil
    }

    var loomRevealedRichContentSize: CGSize {
        guard let richLayout else { return .zero }
        guard isRevealAnimationActive, let progress = resolvedRevealProgress, let costMap = richCostMap else { return richLayout.contentSize }
        let revealed = costMap.revealedContentSize(revealedCount: progress.cursor, layout: richLayout, draftCursors: progress.draftCursors)
        return CGSize(width: min(richLayout.contentSize.width, revealed.width), height: min(richLayout.contentSize.height, revealed.height))
    }

    func loomApplyRevealProgress(cursor: Int, draftCursors: [InstantPageV2RevealCostMap.DraftSegmentKey: Int]) {
        let previous = loomRevealedRichContentSize
        let progress = RichDraftRevealProgress(cursor: cursor, draftCursors: draftCursors)
        revealProgress = progress
        _ = instantPageStreamRevealCursors.modify { values in
            var updated = values
            updated[stableId] = progress
            return updated
        }
        if richStreaming, previous != loomRevealedRichContentSize {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.measuredWidth > 0 else { return }
                self.measure(self.measuredWidth)
            }
        }
    }

    func loomFinishReveal() {
        revealProgress = nil
        _ = instantPageStreamRevealCursors.modify { values in
            var updated = values
            updated.removeValue(forKey: stableId)
            return updated
        }
    }
}

extension ChatCompactTextItem: ChatLoomRichDocumentHost {
    var richDocumentLayout: InstantPageV2Layout { richLayout ?? InstantPageV2Layout(contentSize: .zero, items: [], detailsIndices: []) }
    var richDocumentDownload: AutomaticMediaDownloadSettings { entry.additionalData.automaticDownload.settings }
    var richDocumentAutoplay: AutoplayMediaPreferences { entry.autoplayMedia }
    var richDocumentMediaCorners: ImageCorners? { isList ? nil : messageBubbleCorners(incoming: isIncoming, neighbors: neighbors, inset: 1) }
    var richDocumentBubbled: Bool { !isList }
}
