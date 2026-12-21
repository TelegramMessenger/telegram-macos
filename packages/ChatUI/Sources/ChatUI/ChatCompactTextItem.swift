import Cocoa
import InAppSettings
import ChatHistoryModel
import ChatModeTypes
import InputTextView
import InlineStickerLayer
import InstantPageRendering
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import HostedRows
import LoomAppKit; import Colors; import FoundationUtils
import InputView
import Quartz.ImageKit
import InputDataUI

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

    override func resizeAnchor(previous: HostedRowItem) -> HostedRowResizeAnchor? {
        historyResizeAnchor(previous: previous)
    }
    let textSpans: ChatTextSpans
    var shownText: ChatTextValue { body?.value ?? textSpans }
    private let strokeLinks: Bool
    private let highlight: NSRange?
    private lazy var interactions: TextViewInteractions = bodyInteractions()
    private(set) lazy var reactionsLayout: ChatReactionsLayout? = message.flatMap { message in
        ChatCompactReactions.layout(message, entry: entry, interaction: chatInteraction, presentation: presentation, isIncoming: isIncoming, isList: isList,
                                    canApply: { [weak self] in self?.reactionIsEligible ?? false })
    }
    private let foldsBody: Bool
    private(set) var foldedBody: ChatLoomFoldedText?
    private let newsMayItems: Bool?
    private var newsLabel: (text: TelegramTextLayout, width: CGFloat)?
    var newsInteractions: (interactions: TextViewInteractions, mayItems: Bool)? { newsMayItems.map { (interactions, $0) } }
    let dateText: ChatTextSpans?
    private let stampMarks: (sent: Bool, read: Bool)?
    private let statusLook: ChatHistoryStatus.Look
    let neighbors: MessageBubbleImageNeighbors
    var leading: Bool { geometry?.leading ?? isIncoming }
    var mask: (CGImage, NSEdgeInsets) { messageBubbleMaskImage(incoming: leading, neighbors: neighbors) }
    private(set) var shimmerMask: CGImage?
    let previewReply: ReplyModel?
    private(set) var geometry: ChatCompactRowGeometry?
    private(set) var body: ChatHostSelectableText?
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
    private let textAttributeFamilies: ChatLoomBubbleFamilies?
    let factCheckLayout: FactCheckMessageLayout?
    let original: WPArticleLayout?
    let webpageLayout: WPLayout?
    private var measuredPreviewWidth: CGFloat?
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
    private struct ShowMore {
        let text: ChatHostSelectableText
        let size: CGSize
        let width: CGFloat
        let mask: CGImage?
    }
    private var showMoreText: ShowMore?
    private(set) var richLayout: InstantPageV2Layout?
    private(set) var richTheme: InstantPageTheme?
    private var richLayoutWidth: CGFloat?
    private(set) var richTrailingTextTop: CGFloat?
    private var hasRichTrailingText: Bool { richPage != nil && !richStreaming && message?.text.isEmpty == false && shownText.length > 0 }
    let appUpdate: ChatCompactAppUpdate?
    private(set) var appUpdateLayout: ChatCompactAppUpdate.Layout?
    private struct MeasuredLayoutCache {
        var blockWidth: CGFloat
        var unforwardedWidth: CGFloat
        var listAvatarColumn: Bool
        var input: ChatCompactRowGeometry.Input
        var markupWidth: CGFloat?
        var markupScale: CGFloat
    }
    private var measuredWidth: CGFloat = 0
    private var measuredSelecting = false
    private var measuredLayoutCache: MeasuredLayoutCache?
    private var singleLineBodyMinWidth: CGFloat?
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
        guard let statusLook = ChatHistoryStatus.look(.init(list: isList, incoming: isIncoming), presentation: presentation) else { return nil }
        self.statusLook = statusLook
        if !isNewsPreview, message.tags.contains(.pinned), let icon = statusLook.icon("pinIcon") {
            self.pin = (icon, ChatCompactRowGeometry.pinFrame(icon.backingSize))
        } else {
            self.pin = nil
        }
        if isNewsPreview {
            self.chrome = .init(chat: .user, peer: nil, header: nil, avatarInset: 0)
            self.listHeader = nil
        } else if isList {
            guard let chat = chatKind ?? ChatCompactChrome.chat(message, interaction: interaction, text: true) else { return nil }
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
            guard var chrome = ChatCompactChrome.layout(message, itemType: itemType, interaction: interaction, presentation: presentation, isIncoming: isIncoming, chatKind: chatKind, text: true,
                                                         lead: entry.additionalData.messageEffect == nil ? 0 : ChatCompactRowGeometry.effectLead) else { return nil }
            chrome.reviewsShare = chrome.chat != .channel && ChatCompactChrome.reviewsShare(message, peer: chrome.peer, interaction: interaction)
            if chrome.chat != .channel {
                guard let views = ChatCompactChrome.views(message, interaction: interaction, presentation: presentation, isIncoming: isIncoming, isList: false,
                                                          lead: entry.additionalData.messageEffect == nil ? 0 : ChatCompactRowGeometry.effectLead) else { return nil }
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
        let editLead = chrome.channel?.rightLead ?? (isList || entry.additionalData.messageEffect == nil ? 0 : ChatCompactRowGeometry.effectLead)
        guard let edit = isNewsPreview ? .some(nil) : ChatCompactChrome.edit(message, interaction: interaction, look: statusLook,
                                                lead: (pin?.frame.maxX ?? 0) + editLead) else { return nil }
        self.edit = typingDraft ? nil : edit
        guard let paid = ChatCompactChrome.paid(message, presentation: presentation, isIncoming: isIncoming, lead: edit?.lead ?? editLead, isList: isList) else { return nil }
        self.paid = paid
        if typingDraft, pin != nil || paid != nil || chrome.channel != nil || entry.additionalData.messageEffect != nil || isFailed || sending { return nil }
        var read = isRead
        if let peer = coreMessageMainPeer(message) as? TelegramUser, peer.botInfo != nil || peer.id == context.peerId, !peer.flags.contains(.isSupport) {
            read = true
        }
        self.isRead = read
        func wpPresentation() -> WPLayoutPresentation {
            let bubble = presentation.chat.bubble(isIncoming, !isList)
            return WPLayoutPresentation(text: bubble.text,
                                        activity: presentation.chat.webPreviewActivity(context.peerNameColors, message: message, account: context.account, bubbled: !isList),
                                        link: bubble.link, selectText: bubble.selectText,
                                        ivIcon: presentation.chat.instantPageIcon(isIncoming, !isList, presentation: presentation), renderType: isList ? .list : .bubble,
                                        pattern: presentation.chat.webPreviewPattern(message))
        }
        if let factCheck = message.factCheckAttribute, case .Loaded = factCheck.content {
            self.factCheckLayout = FactCheckMessageLayout(message, factCheck: factCheck, context: context, presentation: wpPresentation(), chatInteraction: interaction,
                                                          revealed: entry.additionalData.factCheckRevealed)
        } else {
            self.factCheckLayout = nil
        }

        if let content = ChatCompactTextEntry.editedOriginal(message, entry: entry, interaction: interaction) {
            self.original = WPArticleLayout(with: content, context: context, chatInteraction: interaction, parent: message, fontSize: presentation.fontSize, presentation: wpPresentation(),
                                            approximateSynchronousValue: false, downloadSettings: entry.additionalData.automaticDownload.settings,
                                            autoplayMedia: entry.autoplayMedia, theme: presentation, mayCopyText: !message.isCopyProtected(cachedData: interaction.presentation.cachedData))
        } else {
            self.original = nil
        }
        if case let .content(loaded)? = ChatCompactTextEntry.webpage(message, entry: entry, interaction: interaction) {
            let preview = ChatWebpagePreview(loaded, message: message)
            let content = preview.content
            let wp = wpPresentation()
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
        self.measuredPreviewWidth = self.webpageLayout != nil ? ChatCompactRowGeometry.webpageBlockWidth : nil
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
            if !document.streaming && document.draftGroups.isEmpty {
                self.richLayout = probe
                self.richLayoutWidth = 320
            }
        } else {
            self.richPage = nil
        }

        let chat = presentation.chat
        let bubbled = !isList
        let restricted = message.restrictedText(context.contentSettings)
        let replacement = ChatCompactTextEntry.replacementText(message, entry: entry)
        let sourceEntities: [MessageTextEntity]
        var hasBlocks = false
        var hasQuote = false
        if restricted == nil {
            sourceEntities = replacement?.entities ?? message.textEntitiesAttribute?.entities ?? []
            for entity in sourceEntities {
                switch entity.type {
                case .BlockQuote, .Pre:
                    hasBlocks = true
                    hasQuote = true
                case .Code:
                    hasBlocks = true
                default:
                    break
                }
            }
        } else {
            sourceEntities = []
        }
        self.strokeLinks = chat.bubble(isIncoming, bubbled).strokeLinks
        let sourceText = replacement?.text ?? message.text
        let body: String
        let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void = { [weak interaction] peerId, toChat, postId, initialAction in
            interaction?.openInfoFromMessage(peerId, toChat, postId, toChat ? (initialAction ?? .source(message.id, nil)) : initialAction, message: message)
        }
        let ignoreLinks = !entry.additionalData.canHighlightLinks && isIncoming
        if let restricted {
            body = restricted
            self.textSpans = ChatTextSpans(restricted, color: presentation.colors.grayText, font: .italic(presentation.fontSize))
            self.rich = false
            self.textAttributeFamilies = []
        } else {
            let spans = ChatMessageEntities.bodySpans(sourceText, entities: sourceEntities, message: message, context: context, fontSize: presentation.fontSize,
                                                      openInfo: openInfo, botCommand: interaction.sendPlainText, hashtag: interaction.hashtag, applyProxy: interaction.applyProxy,
                                                      textColor: chat.bubble(isIncoming, bubbled).text, linkColor: chat.bubble(isIncoming, bubbled).link,
                                                      monospacedCode: chat.bubble(isIncoming, bubbled).monospacedCode,
                                                      openPhoneNumber: interaction.openPhoneNumberContextMenu, openTonAddress: interaction.openTonAddressContextMenu,
                                                      ignoreLinks: ignoreLinks, spoilers: true,
                                                      emoji: LockdownContentPolicy.restricts(message) ? .dropped : .embedded(message.associatedMedia),
                                                      blocks: hasQuote ? ChatCompactTextEntry.blocks(message, entry: entry, interaction: interaction, presentation: presentation,
                                                                                                     incoming: isIncoming, bubbled: bubbled, syntax: true) : nil,
                                                      mediaDuration: hasBlocks ? ChatMessageTimecode.mediaDuration(for: message) : nil)
                .flatMap({ spans in
                    guard message.id.peerId.namespace == Namespaces.Peer.SecretChat else { return spans }
                    let detected = ChatHistoryLink.linkValues(in: spans.string, type: [.Url, .Mention], context: context, openInfo: interaction.openInfo)
                    return spans.overlaying(links: detected, color: chat.bubble(isIncoming, bubbled).link)
                }) ?? ChatTextSpans(sourceText, color: chat.bubble(isIncoming, bubbled).text, font: .normal(presentation.fontSize))
            body = spans.string
            self.textSpans = spans
            let rich = !spans.spoilerRanges.isEmpty || !spans.emojis.isEmpty
            self.rich = rich
            var families: ChatLoomBubbleFamilies = rich ? .richText : []
            if !spans.links.isEmpty { families.insert(.links) }
            if spans.marks.contains(where: { if case .spoiler = $0.mark { return false } else { return true } }) { families.insert(.entities) }
            self.textAttributeFamilies = spans.hasBlocks ? (rich ? families.union(.richText) : nil) : families
        }
        let loadingStory = ChatCompactTextEntry.isLoadingStory(message, context: context)
        self.isLoadingStory = loadingStory
        self.hasNoBody = body.isEmpty && ChatCompactTextEntry.hasNoBody(message, loading: loadingStory)
        self.spoilerColor = isList ? chat.bubble(isIncoming, false).text : chat.bubble(isIncoming, true).grayText
        self.spoilerRevealed = interaction.presentation.interfaceState.revealedSpoilers.contains(message.id)
        self.appUpdate = isPreview || restricted != nil ? nil
            : ChatCompactAppUpdate(message: message, presentation: presentation, isIncoming: isIncoming, bubbled: !isList)
        self.highlight = entry.additionalData.highlightFoundText.flatMap { body.range(of: $0.query, options: .caseInsensitive) }.map { NSRange($0, in: body) }
        let contents = interaction.mode.customChatContents
        let assistantAnswer = !isPreview && self.richPage == nil && isIncoming && contents?.kind.isAIAssistant == true
        let thinking = assistantAnswer && contents?.isThinking(message) == true
        let needsStreamBegin = !isPreview && self.richPage == nil && (typingDraft || (assistantAnswer && (thinking || contents?.isStreaming(message) == true)))
        let needsStreamUpdate = !thinking && !isPreview && self.richPage == nil
        let streamWindow: ChatCompactStreamReveal.Window?
        if needsStreamBegin || needsStreamUpdate {
            let revealKey = AnyHashable(message.stableId)
            if needsStreamBegin {
                ChatCompactStreamReveal.begin(revealKey)
            }
            streamWindow = needsStreamUpdate ? ChatCompactStreamReveal.update(revealKey, text: body) : nil
        } else {
            streamWindow = nil
        }
        self.isThinking = thinking
        self.streamWindow = streamWindow.flatMap { $0.reveal(at: CACurrentMediaTime()) == nil ? nil : $0 }
        let animatesText = restricted == nil && (thinking || self.streamWindow != nil)
        self.foldsBody = !isNewsPreview && (hasBlocks || animatesText)
        self.newsMayItems = isNewsPreview ? !message.isCopyProtected(cachedData: interaction.presentation.cachedData) : nil

        let ordinaryBubble = !isList && !isPreview && !self.rich && self.richPage == nil && self.webpageLayout == nil && self.original == nil
        self.stampMarks = ordinaryBubble ? ChatHistoryStatus.receipts(incoming: isIncoming, sending: delivery.sending, failed: delivery.failed,
                                                                      typing: typingDraft, log: interaction.isLogInteraction, read: read) : nil
        let dateText: ChatTextSpans?
        if !isNewsPreview, Self.showsDate(interaction), typingDraft || (!hidesTimestamp && !thinking) {
            let date = Date(timeIntervalSince1970: TimeInterval(message.timestamp) - context.timeDifference)
            let stamp = ChatCompactChrome.stampTime(message, interaction: interaction, date: date, text: true)
            dateText = .init(stamp, color: statusLook.ink, font: statusLook.font)
        } else {
            dateText = nil
        }
        self.dateText = typingDraft || hidesTimestamp || thinking ? nil : dateText
        self.hiddenDateWidth = typingDraft ? dateText.map {
            $0.layout(width: .greatestFiniteMagnitude, lines: 1, mode: .textView)?.size.width ?? 0
        } : nil

        let merged = itemType.mergedSides
        let keyboard = !isList && message.isHasInlineKeyboard
        self.neighbors = ChatCompactChrome.isThreadRoot(message, interaction: interaction) ? .extracted : ChatHistoryMetrics.bubbleNeighbors(mergedAbove: merged.above, mergedBelow: merged.below || keyboard, side: keyboard)
        if isPreview, !isNewsPreview, let reply = message.replyAttribute, let source = message.associatedMessages[reply.messageId] {
            let colors = chat.replyTitle(message: message, incoming: isIncoming, bubbled: bubbled, hasBubble: bubbled, context: context, presentation: presentation)
            let palette = presentation.colors
            let enabledText = bubbled ? (isIncoming ? palette.chatReplyTextEnabledBubble_incoming : palette.chatReplyTextEnabledBubble_outgoing) : palette.chatReplyTextEnabled
            let icon = bubbled ? (isIncoming ? presentation.icons[.message_quote_bubble_incoming] : presentation.icons[.message_quote_bubble_outgoing]) : presentation.icons[.message_quote_accent]
            let background = bubbled ? chat.bubble(isIncoming, true).background : palette.background
            let accessory = ChatAccessoryPresentation(background: background, colors: colors, enabledText: enabledText, disabledText: colors.main,
                                                      quoteIcon: icon, pattern: chat.replyPattern(message), giftEmojiFileId: chat.replyGiftEmojiId(message), app: presentation)
            self.previewReply = ReplyModel(message: message, replyMessageId: reply.messageId, context: context, replyMessage: source, presentation: accessory)
        } else {
            self.previewReply = nil
        }
        super.init(initialSize, stableId: entry.stableId)
        if isNewsPreview {
            restrictCopying(interactions, message: message, chatInteraction: interaction, isBlocked: { [weak self] in
                self?.newsMayItems == false
            })
        }
        (webpageLayout as? WPMediaLayout)?.parameters?.showMedia = { [weak self] message in
            self?.openWebpageMedia(message)
        }
    }

    var firstMessage: Message? { message }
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
            guard content.map(layout, at: .zero), content.hasDrawable else { return false }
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
        var body = CGRect(x: bubble.minX + (leading ? addition : 0), y: bubble.minY, width: bubble.width - addition, height: bubble.height)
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
        let webpage = RichTextPreviewLayout.webpage(page)
        return layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: width, horizontalInset: 0, theme: theme,
                                   toggledDetails: toggled ?? entry.additionalData.detailsExpanded, fitToWidth: true, computeRevealCharacterRects: reveal,
                                   codeSyntaxThemeKeys: ChatHistoryUIHooks.shared.generateSyntaxThemeParams(presentation, bubbled, isIncoming),
                                   codeTextColor: presentation.chat.bubble(isIncoming, bubbled).monospacedPre,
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
        showChatGallery(context: context, message: message, chatHistory, (webpageLayout as? WPMediaLayout)?.parameters, type: .alone,
                        chatMode: chatInteraction.mode, chatLocation: chatInteraction.chatLocation, cachedPeerData: chatInteraction.presentation.cachedData,
                        analyticsContext: chatInteraction.captureAnalyticsContext())
    }
    var canHasFloatingPhoto: Bool {
        guard !isThreadRoot, !chatInteraction.mode.isSavedMode else { return false }
        if !isList && chrome.showsWideAvatar(rowWidth: width) { return true }
        guard isIncoming else { return false }
        return chrome.avatarInset > 0 || (listHeader != nil && !chatInteraction.assistantLayout) || (isList && verifyCodeAvatar)
    }
    var peer: Peer? { chrome.peer }

    func openInfo() {
        guard let peer = chrome.peer, peer.id.id._internalGetInt64Value() != 0, let message else { return }
        context.engine.messages.ensureMessagesAreLocallyAvailable(messages: [.init(message)])
        chatInteraction.openInfoFromMessage(peer.id, !(peer is TelegramUser), nil, nil, message: message)
    }

    static func showsDate(_ interaction: ChatInteraction) -> Bool {
        interaction.mode.customChatContents.map { $0.kind.isLocalConversation } ?? true
    }

    private var fullDateFacts: ChatMessageFullDate? {
        guard let message, dateText != nil else { return nil }
        return ChatMessageFullDate(message, timeDifference: context.timeDifference, signature: chrome.channel?.signatureName, editDate: edit?.date)
    }

    var fullDate: String? { fullDateFacts?.text }

    var countdownText: String? {
        guard let message else { return nil }
        return fullDateFacts?.autoDeleteTooltip(message, now: chatInteraction.interactionContext.timestamp)
    }

    var compactVerification: Peer? { (chrome.header ?? listHeader)?.verification }

    override var isSelectable: Bool {
        guard let message, chatInteraction.chatLocation.threadMsgId != message.id else { return false }
        return !Namespaces.Message.allEphemeral.contains(message.id.namespace)
    }
    override var height: CGFloat { geometry.map { $0.height + bubbleGapDelta } ?? 0 }

    var listCommentsFrame: CGRect? {
        guard isList, let comments = chrome.comments, let geometry else { return nil }
        let height = ChatCompactChrome.Comments.height
        return CGRect(x: geometry.contentFrame.minX, y: geometry.height - 2 - height, width: max(geometry.contentSize.width, comments.width + 10), height: height)
    }
    override var instantlyResize: Bool { isPreview }

    override var allowsBackgroundHit: Bool {
        !mountsOrdinaryPreviewDirectly || !chatInteraction.disableSelectAbility
    }

    var isNewsPreview: Bool { newsMayItems != nil }

    var previewText: TelegramTextLayout? {
        guard let geometry else { return nil }
        guard newsMayItems == nil else { return newsLabel?.text }
        let label = textSpans.paragraph.layout(width: geometry.blockWidth).selectable(interactions: interactions, mayItems: mayItems, alwaysStaticItems: true, strokeLinks: strokeLinks, selectText: presentation.chat.bubble(isIncoming, !isList).selectText)
        if let selected = menuTextLayout()?.selectedRange { label.selectedRange = selected }
        return label
    }

    func newsText(width: CGFloat) -> TelegramTextLayout? {
        guard let newsMayItems else { return nil }
        if let newsLabel, newsLabel.width == width { return newsLabel.text }
        let layout = textSpans.paragraph.layout(width: width)
        let label = layout.selectable(interactions: interactions, mayItems: newsMayItems, alwaysStaticItems: true, strokeLinks: strokeLinks, spoilerColor: spoilerRevealed ? nil : spoilerColor, selectText: presentation.chat.bubble(isIncoming, !isList).selectText, replacing: newsLabel?.text)
        newsLabel = (label, width)
        return label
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
        let stamp = hidesTimestamp || date != nil ? nil : dateText?.layout(width: 10_000)
        let dateHost = hidesTimestamp ? nil : date?.host ?? stamp?.host
        let insets = chrome.insets
        let right = right(date: dateHost?.size)
        let listFrames = isList ? ChatCompactRowGeometry.rightFrames(right, isIncoming: isIncoming, isList: true, leading: paid?.lead ?? edit?.lead ?? (insets.rightLead + pinLead)) : nil
        let listDateWidth = listHeader.map { _ in
            hidesTimestamp ? listFrames?.width ?? 0 : dateHost?.size.width ?? hiddenDateWidth ?? 20
        }
        let listAvatarColumn = ChatCompactChrome.listAvatarColumn(chatInteraction)
        let column = ChatCompactRowGeometry.textColumn(width: width, incoming: isIncoming, list: isList, avatarColumn: listAvatarColumn,
                                                       vertical: verticalMonoforum, webpage: preview != nil, chrome: insets, buttons: insets.sideButtons,
                                                       right: typingDraft ? 0 : listFrames?.width ?? 0, date: listDateWidth)
        let availableBlockWidth: CGFloat = column["available"]?.asFiniteDouble ?? 0
        let unforwardedWidth: CGFloat = column["page"]?.asFiniteDouble ?? 0
        var blockWidth = availableBlockWidth
        if let cache = measuredLayoutCache,
           !richStreaming,
           previewReply == nil,
           appUpdate == nil,
           cache.blockWidth == availableBlockWidth,
           cache.unforwardedWidth == unforwardedWidth,
           cache.listAvatarColumn == listAvatarColumn {
            var input = cache.input
            input.rowWidth = width
            input.selecting = selecting
            let updatedGeometry = ChatCompactRowGeometry(input)
            geometry = updatedGeometry
            if let source = chrome.markup {
                let content = updatedGeometry.contentSize.width
                let markupWidth = !isList ? updatedGeometry.bubbleFrame.width - ChatCompactRowGeometry.additionInset : preview != nil || content >= 200 ? content : max(content, min(updatedGeometry.blockWidth, 320))
                let scale = System.backingScale
                if markup == nil || cache.markupWidth != markupWidth || cache.markupScale != scale {
                    markup = ChatCompactChrome.markup(source, width: markupWidth, scale: scale)
                    measuredLayoutCache?.markupWidth = markupWidth
                    measuredLayoutCache?.markupScale = scale
                }
                if markup == nil {
                    geometry = nil
                }
            } else {
                markup = nil
            }
            return
        }
        measuredLayoutCache = nil
        if let frames = listFrames, let listHeader {
            listAuthor = listHeader.truncatedAuthor(width: blockWidth - (listHeader.badge?.layoutSize.width ?? 0) - listHeader.boostWidth - listHeader.verificationInset - listHeader.statusWidth - frames.width)
        }
        if let preview {
            blockWidth = column["preview"]?.asFiniteDouble ?? Double(blockWidth)
            if measuredPreviewWidth != blockWidth {
                preview.measure(width: blockWidth)
                measuredPreviewWidth = blockWidth
            }
            if !isList { blockWidth = min(preview.size.width, blockWidth) }
        }
        let chat = presentation.chat
        let selectText = chat.bubble(isIncoming, !isList).selectText
        let content: ChatCompactRowGeometry.Body
        appUpdateLayout = dateText == nil || dateHost != nil ? appUpdate?.layout(width: blockWidth) : nil
        if let appUpdateLayout {
            body = nil
            content = .init(size: appUpdateLayout.size, lastLine: appUpdateLayout.toggle == nil && !LoomView.interfaceRightToLeft ? (appUpdateLayout.tailMaxX, false) : nil,
                            forcesLine: appUpdateLayout.toggle != nil || LoomView.interfaceRightToLeft)
        } else if let news = newsText(width: blockWidth) {
            content = .init(size: news.layoutSize, lastLine: nil, forcesLine: false)
        } else if let richPage, let richTheme {
            guard dateText == nil || dateHost != nil else {
                geometry = nil
                date = nil
                shimmerMask = nil
                return
            }
            let reveal = isRevealAnimationActive
            if richLayoutWidth != blockWidth || richLayout == nil || (reveal && richCostMap == nil) {
                let layout = Self.layoutRich(richPage, width: blockWidth, theme: richTheme, presentation: presentation, isIncoming: isIncoming, bubbled: !isList, entry: entry,
                                             reveal: reveal, draftGroups: richDraftGroups)
                richLayout = layout
                richCostMap = reveal ? layout.computeRevealCostMap() : nil
                richLayoutWidth = blockWidth
            }
            let layout = richLayout ?? InstantPageV2Layout(contentSize: .zero, items: [], detailsIndices: [])
            if richShowsMore {
                if showMoreText?.width != blockWidth {
                    let title = ChatTextSpans(L.chat.richTextShowMore, color: chat.bubble(isIncoming, !isList).link, font: .normal(richTheme.textCategories.paragraph.font.size))
                    if let text = ChatHostSelectableText(title, width: blockWidth, mode: .textView, mayItems: true, alwaysStaticItems: true),
                       let line = ChatHostSelectableText(title, width: blockWidth, lines: 1, mode: .textView) {
                        showMoreText = ShowMore(text: text, size: line.layoutSize, width: blockWidth, mask: line.blockMask(color: .black.withAlphaComponent(0.4)))
                    }
                }
            } else {
                showMoreText = nil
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
            } else if let more = showMoreText {
                richContent = .init(size: CGSize(width: max(layout.contentSize.width, more.size.width),
                                                 height: layout.contentSize.height + ChatLoomDrawnRichText.showMoreTopInset + more.size.height + ChatHistoryMetrics.defaultContentInnerInset),
                                    lastLine: (more.size.width, true), forcesLine: false)
            } else {
                let last = lastTextLineFrameV2IfLastItemIsText(in: layout)
                var lines = 0
                for item in layout.items {
                    if case let .text(text) = item { lines += text.textItem.lines.count }
                }
                let separate = !isList && last == nil && dateText != nil
                richContent = .init(size: CGSize(width: layout.contentSize.width, height: layout.contentSize.height + (separate ? 0 : ChatHistoryMetrics.defaultContentInnerInset)),
                                    lastLine: LoomView.interfaceRightToLeft ? nil : last.map { ($0.maxX, lines <= 1) }, forcesLine: last == nil || LoomView.interfaceRightToLeft)
            }
            richTrailingTextTop = nil
            if hasRichTrailingText {
                let trailing: ChatCompactRowGeometry.Body
                if foldsBody {
                    trailing = measureFoldedBody(width: blockWidth, selectText: selectText)
                } else {
                    guard let host = bodyHost(blockWidth, selectText: selectText) else {
                        geometry = nil
                        body = nil
                        date = nil
                        shimmerMask = nil
                        return
                    }
                    trailing = .init(host)
                }
                let more = showMoreText.map { ChatLoomDrawnRichText.showMoreTopInset + $0.size.height } ?? 0
                let top = layout.contentSize.height + more + ChatHistoryMetrics.defaultContentInnerInset
                richTrailingTextTop = top
                richContent = .init(size: CGSize(width: max(richContent.size.width, trailing.size.width), height: top + trailing.size.height),
                                    lastLine: trailing.lastLine, forcesLine: trailing.forcesLine)
            }
            content = richContent
        } else if foldsBody {
            guard dateText == nil || dateHost != nil else {
                geometry = nil
                date = nil
                shimmerMask = nil
                return
            }
            content = measureFoldedBody(width: blockWidth, selectText: selectText)
        } else if hasNoBody {
            body = nil
            content = .init(size: isLoadingStory ? Self.loadingStorySize(blockWidth: blockWidth) : .zero, lastLine: nil, forcesLine: false)
        } else {
            let host: LoomHostTextLayout
            if !rich, blockWidth.isFinite, let existing = body?.host, let minWidth = singleLineBodyMinWidth, blockWidth >= minWidth, dateText == nil || dateHost != nil {
                host = existing
            } else {
                guard let built = bodyHost(blockWidth, selectText: selectText), dateText == nil || dateHost != nil else {
                    geometry = nil
                    body = nil
                    date = nil
                    shimmerMask = nil
                    singleLineBodyMinWidth = nil
                    return
                }
                host = built
                if !rich, built.lines.count == 1, let line = built.lines.first {
                    let range = CTLineGetStringRange(line)
                    if range.location == 0 && range.length == built.string.length {
                        let typographic = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                        singleLineBodyMinWidth = ceil(max(built.size.width, typographic)) + 1
                    } else {
                        singleLineBodyMinWidth = nil
                    }
                } else {
                    singleLineBodyMinWidth = nil
                }
            }
            content = .init(host)
        }
        if ChatCompactTextEntry.showsShimmer(entry) {
            shimmerMask = textSpans.paragraph.layout(width: blockWidth).blockMask(color: .blackTransparent)
        } else {
            shimmerMask = nil
        }
        if let dateHost, let dateText, stamp?.selectionText != nil {
            date = ChatHostSelectableText(host: dateHost, value: dateText, interactions: TextViewInteractions(), mayItems: false, selectText: selectText)
        }
        compactForward = ChatCompactForward.measure(chrome.forward, blockWidth: blockWidth, leadingInset: isList ? leftInset - ChatCompactRowGeometry.leftInset : 0)
        var reactions: ChatCompactRowGeometry.Reactions?
        if newsMayItems == nil, let layout = reactionsLayout {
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
            ChatCompactVisibilityBadge.Layout(title: $0, incoming: isIncoming, maxWidth: blockWidth)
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
        let computedGeometry = ChatCompactRowGeometry(input)
        geometry = computedGeometry
        var cachedMarkupWidth: CGFloat?
        let markupScale = System.backingScale
        if let source = chrome.markup {
            let content = computedGeometry.contentSize.width
            let width = !isList ? computedGeometry.bubbleFrame.width - ChatCompactRowGeometry.additionInset : preview != nil || content >= 200 ? content : max(content, min(computedGeometry.blockWidth, 320))
            cachedMarkupWidth = width
            markup = ChatCompactChrome.markup(source, width: width, scale: markupScale)
            if markup == nil {
                self.geometry = nil
            }
        } else {
            markup = nil
        }
        if geometry != nil, !richStreaming, previewReply == nil {
            measuredLayoutCache = MeasuredLayoutCache(blockWidth: availableBlockWidth, unforwardedWidth: unforwardedWidth, listAvatarColumn: listAvatarColumn,
                                                      input: input, markupWidth: cachedMarkupWidth, markupScale: markupScale)
        }
    }

    private func bodyHost(_ width: CGFloat, selectText: NSColor) -> LoomHostTextLayout? {
        let highlight = rich ? nil : self.highlight.map { ($0, presentation.colors.accentIcon.withAlphaComponent(0.5).cgColor) }
        guard let candidate = ChatHostSelectableText(textSpans, width: width, mode: rich ? .textView : .compact, interactions: interactions,
                                                     mayItems: mayItems, alwaysStaticItems: true, selectText: selectText, strokeLinks: strokeLinks,
                                                     spoilerColor: spoilerRevealed ? nil : spoilerColor, highlight: highlight) else { return nil }
        if let selected = body?.selectedRange { candidate.selectedRange = selected }
        body = candidate
        return candidate.host
    }

    private func bodyFamilies(_ host: LoomHostTextLayout) -> ChatLoomBubbleFamilies? {
        guard var used = textAttributeFamilies else { return nil }
        if !host.backgroundFills.isEmpty { used.insert(.links) }
        if !host.fills.isEmpty { used.insert(.entities) }
        return used
    }

    private func measureFoldedBody(width: CGFloat, selectText: NSColor) -> ChatCompactRowGeometry.Body {
        let activeRanges = foldedBody?.blocks.compactMap { block -> (NSRange, Int)? in
            block.text.hasSelectText ? (block.text.selectedRange.range, block.fold.index) : nil
        } ?? (richPage == nil ? selectManager.findAll(entry.stableId) : [])
        let measured = ChatLoomFoldedText(spans: textSpans, revealed: entry.additionalData.quoteRevealed, interactions: interactions, strokeLinks: strokeLinks,
                                          spoilerColor: spoilerRevealed ? nil : spoilerColor, mayItems: mayItems, selectText: selectText, width: width,
                                          identifiesBlocks: streamWindow == nil && !isThinking, thinking: isThinking)
        for block in measured.blocks {
            if let range = activeRanges.first(where: { $0.1 == block.fold.index })?.0.intersection(NSRange(location: 0, length: block.text.value.length)) {
                block.text.selectedRange.range = range
            }
        }
        foldedBody = measured
        let rtl = !ChatCompactRowGeometry.timeFollows(lineIsRTL: measured.lastLine?.isRightToLeft == true)
        let lastLine: (CGFloat, Bool)? = rtl ? nil : measured.lastLine.map {
            measured.lastLineIsBlock ? (measured.size.width, false) : ($0.frame.width, measured.lineCount == 1)
        }
        return .init(size: measured.size, lastLine: lastLine, forcesLine: rtl)
    }

    private var mayItems: Bool {
        guard let message else { return true }
        return !message.isCopyProtected(cachedData: chatInteraction.presentation.cachedData)
    }


    var stateIcon: CGImage? {
        if let stampMarks { return stampMarks.sent ? statusLook.icon("stateIcon") : nil }
        return isIncoming || sending || isFailed || typingDraft || chatInteraction.isLogInteraction ? nil : statusLook.icon("stateIcon")
    }

    var readIcon: CGImage? {
        if let stampMarks { return stampMarks.read ? statusLook.icon("readIcon") : nil }
        return stateIcon != nil && isRead ? statusLook.icon("readIcon") : nil
    }

    private func right(date: CGSize?) -> ChatCompactRowGeometry.Right {
        ChatCompactRowGeometry.Right(date: date, state: stateIcon?.backingSize, read: readIcon?.backingSize, sending: sending && !isFailed,
                                     failed: isFailed ? statusLook.icon("failedIcon")?.backingSize : nil, effect: historyMessageEffect != nil, hidesDate: hidesTimestamp)
    }

    private func bodyInteractions() -> TextViewInteractions {
        let interactions: TextViewInteractions = LinkHooks.shared.globalLinkExecutor()
        let messageId = message?.id
        let linkType = interactions.makeLinkType
        interactions.processURL = { [weak self, weak chatInteraction] link in
            guard let messageId else { return }
            if let self, self.foldsBody, let message = self.message, case .code = linkType((link, "")),
               showCopyRestriction(message, chatInteraction: self.chatInteraction) { return }
            chatInteraction?.processMessageLink(link, messageId: messageId)
        }
        interactions.copy = { [weak self] in
            if let self, self.foldsBody, let message = self.message, showCopyRestriction(message, chatInteraction: self.chatInteraction) {
                return true
            }
            selectManager.copy(selectManager)
            return !selectManager.isEmpty
        }
        interactions.copyToClipboard = { text in
            Platform.current.pasteboard.copy(text)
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

    var richTextMayItems: Bool { mayItems }

    func configureRichTextLinks(_ interactions: TextViewInteractions) {
        interactions.processURL = { [weak self] value in
            guard let self, let message = self.message, let link = value as? ChatLoomDrawnRichTextHost.Link else { return }
            let url = link.item.url
            guard !self.isIncoming || self.entry.additionalData.canHighlightLinks || url.hasPrefix("tel:") else { return }
            let interaction = self.chatInteraction
            if let address = link.item.tonAddress {
                if address.utf8.count == 48 { interaction.openTonAddressContextMenu(address) }
            } else if url.hasPrefix("tg://user?id=") {
                if case let .mention(peerId) = ChatInputRichTextEditorLink.parse(url) { interaction.openInfo(peerId, false, nil, nil) }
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
    private var appUpdateBlocks: (layout: ChatCompactAppUpdate.Layout, selectText: NSColor, blocks: [(frame: CGRect, block: ChatHostSelectableText)])?

    private func appUpdateSelectables(_ layout: ChatCompactAppUpdate.Layout) -> [(frame: CGRect, block: ChatHostSelectableText)] {
        let bubble = presentation.chat.bubble(isIncoming, !isList)
        if let cached = appUpdateBlocks, cached.layout == layout, cached.selectText == bubble.selectText {
            return cached.blocks
        }
        var blocks: [(frame: CGRect, block: ChatHostSelectableText)] = []
        for text in layout.texts {
            guard let prepared = ChatCompactAppUpdate.selectable(text, color: bubble.text) else { continue }
            let interactions = bodyInteractions()
            let block = ChatHostSelectableText(host: prepared.host, value: prepared.spans, interactions: interactions, mayItems: mayItems,
                                               alwaysStaticItems: true, selectText: bubble.selectText)
            interactions.menuItems = { [weak self, weak block] type in
                guard let self, let message = self.message else { return .complete() }
                let layout: ChatDrawnSelectableText?
                if let combined = self.appUpdateCombinedSelection() {
                    layout = combined
                } else if let block, block.hasSelectText {
                    layout = block
                } else {
                    layout = self.menuTextLayout()
                }
                return chatMenuItems(for: message, entry: self.entry, textLayout: (layout, type), chatInteraction: self.chatInteraction)
            }
            blocks.append((text.frame, block))
        }
        appUpdateBlocks = (layout, bubble.selectText, blocks)
        return blocks
    }

    func appUpdateCombinedSelection() -> ChatHostSelectableText? {
        let selected: [String] = (appUpdateBlocks?.blocks ?? []).compactMap { entry in
            let range = entry.block.selectedRange.range
            guard entry.block.hasSelectText, range.location != NSNotFound, range.length > 0 else { return nil }
            return entry.block.value.substring(range)
        }
        guard selected.count > 1 else { return nil }
        let joined = ChatPlainTextValue(selected.joined(separator: "\n"))
        let combined = ChatHostSelectableText.menuText(joined, interactions: TextViewInteractions(), mayItems: true, selectText: presentation.colors.selectText)
        combined?.selectedRange.range = NSMakeRange(0, joined.length)
        return combined
    }
    private var richBlocksNext: [String: (entry: ChatLoomDrawnRichTextHost.Entry, block: ChatHostSelectableText)] = [:]

    func richSelectable(_ entry: ChatLoomDrawnRichTextHost.Entry, source: ChatHostSelectableText, id: String) -> ChatDrawnSelectableText? {
        let selectText = presentation.chat.bubble(isIncoming, !isList).selectText
        if let cached = richBlocks[id], cached.entry.size == entry.size, cached.entry.origins == entry.origins, cached.entry.label == entry.label,
           cached.entry.links.elementsEqual(entry.links, by: ==), cached.entry.emojis.elementsEqual(entry.emojis, by: ==),
           cached.entry.spoilers.elementsEqual(entry.spoilers, by: ==),
           cached.block.mayItems == mayItems, cached.block.selectText == selectText {
            richBlocksNext[id] = cached
            return cached.block
        }
        let host = source.host.withLinks(entry.linkRanges(id: "selectable"), paletteIdentity: 0)
        let blockInteractions = bodyInteractions()
        blockInteractions.processURL = source.interactions.processURL
        let block = ChatHostSelectableText(host: host, label: entry.label, interactions: blockInteractions, mayItems: mayItems, alwaysStaticItems: true,
                                           selectText: selectText)
        if let previous = richBlocks[id], previous.entry.label.string == entry.label.string, mayItems {
            block.selectedRange = previous.block.selectedRange
        }
        richBlocksNext[id] = (entry, block)
        blockInteractions.menuItems = { [weak self, weak block] type in
            guard let self, let message = self.message else { return .complete() }
            let layout: ChatDrawnSelectableText?
            if let block, block.hasSelectText { layout = block } else { layout = self.menuTextLayout() }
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

    private func addLoadingStoryPlaceholder(frame: CGRect, extras: inout ChatLoomTextBubble.Extras) -> Bool {
        guard ChatLoomTextBubble.valid(frame) else { return false }
        extras.boxes.append(ChatLoomTextBubble.Box(frame: frame, color: presentation.colors.grayForeground, radius: 8, bar: nil))
        var shimmer = ChatLoomDrawnWebpageMedia.shimmerElement("textShimmer", frame: frame)
        shimmer.color = ChatLoomDrawnPoll.shimmerBase
        shimmer.radius = 8
        shimmer.overlay = true
        extras.rich.append(shimmer)
        return true
    }

    private func menuTextLayout() -> ChatDrawnSelectableText? {
        if let body { return body }
        let selectText = presentation.chat.bubble(isIncoming, !isList).selectText
        let layout = ChatHostSelectableText.menuText(shownText, interactions: interactions, mayItems: mayItems, selectText: selectText)
        if let range = foldedBody?.selectedRange { layout?.selectedRange.range = range }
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
        guard chatInteraction.presentation.canReplyInRestrictedMode, let message, ChatMessageEligibility.allowsPrivateReply(message, accountPeerId: context.peerId),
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
            resendFailed: ChatHistoryRowActions.resend(chatInteraction),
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

    func activate(_ anchor: String, morph: (() -> ModalMorphRegion?)? = nil) -> Bool {
        let parts = anchor.split(separator: ":")
        if parts.count == 3, parts[0] == "richtext", parts[1] == "details" || parts[1] == "quote", let index = Int(parts[2]), let message {
            chatInteraction.toggleDetails(DetailsMessageIndex(messageId: message.id, index: index))
            return true
        }
        if parts.count == 3, parts[0] == "richtext", let index = Int(parts[2]),
           ["media", "file", "finder", "reveal", "transfer"].contains(parts[1]) {
            return ChatLoomDrawnRichText.activateMedia(index, action: String(parts[1]), in: self)
        }
        if let index = ChatLoomDrawnRichText.buttonIndex(anchorId: anchor), let message {
            guard chatInteraction.mode != .preview, let attachment = richButtonAttachment(index) else { return false }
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
        if anchor == ChatCompactAppUpdate.toggleAnchor {
            return toggleAppUpdate()
        }
        if anchor.hasPrefix("webpage") {
            return ChatLoomDrawnRichActions.webpage(anchor, layout: webpageLayout, morph: morph)
        }
        return ChatCompactChrome.activateMarkup(anchor, markup: markup, message: message, interaction: chatInteraction) ?? false
    }

    private func mappedRichContent() -> ChatLoomDrawnRichTextContent? {
        guard let message, let richLayout, let richTheme else { return nil }
        var content = ChatLoomDrawnRichTextContent(theme: richTheme, photo: .init(message: message, account: context.account, copyProtected: false),
                                                   hostsMedia: true, spoilersRevealed: chatInteraction.presentation.interfaceState.revealedSpoilers.contains(message.id))
        return content.map(richLayout, at: .zero) ? content : nil
    }

    private func richButtonAttachment(_ index: Int) -> InstantPageInlineButtonAttachment? {
        guard let buttons = mappedRichContent()?.buttons, buttons.indices.contains(index) else { return nil }
        return buttons[index]
    }

    private func actionableRichButton(_ index: Int) -> InstantPageInlineButtonAttachment? {
        guard chatInteraction.mode != .preview, let attachment = richButtonAttachment(index), attachment.isEnabled else { return nil }
        return attachment
    }

    func isRichButtonActionable(_ index: Int) -> Bool {
        actionableRichButton(index) != nil
    }

    func pressRichButton(_ index: Int) -> (() -> Void)? {
        guard let attachment = actionableRichButton(index) else { return nil }
        attachment.isPressed = true
        ChatLoomDrawnRichTextRefresh.invalidate(self)
        return { [weak self, weak attachment] in
            guard let attachment, attachment.isPressed else { return }
            attachment.isPressed = false
            if let self { ChatLoomDrawnRichTextRefresh.invalidate(self) }
        }
    }

    private func copyRichCode(_ index: Int) -> Bool {
        guard mayItems, let codes = mappedRichContent()?.codes, codes.indices.contains(index) else { return false }
        Platform.current.pasteboard.copy(codes[index])
        LoomAppUI.toast(localizedString("Share.Link.Copied"), for: context.window)
        return true
    }

    private func showMore() -> Bool {
        guard let message, showMoreText != nil else { return false }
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

    private func toggleAppUpdate() -> Bool {
        guard let appUpdate, appUpdateLayout?.toggle != nil else { return false }
        ChatCompactAppUpdate.toggleExpanded(appUpdate.messageId)
        measuredLayoutCache = nil
        if measuredWidth > 0 {
            measure(measuredWidth)
        }
        noteHeightOfRow(animated: true)
        ChatLoomDrawnRichTextRefresh.invalidate(self)
        return true
    }

    private func expandRich(_ page: InstantPage) {
        richPage = isIncoming && !entry.additionalData.canHighlightLinks ? instantPageForSuspiciousSender(page) : page
        richShowsMore = false
        showMoreText = nil
        richLayout = nil
        measuredLayoutCache = nil
        singleLineBodyMinWidth = nil
        if measuredWidth > 0 {
            measure(measuredWidth)
        }
        noteHeightOfRow(animated: true)
        ChatLoomDrawnRichTextRefresh.invalidate(self)
    }

    func drawnBubbleFrame(rowWidth: CGFloat) -> CGRect {
        if rowWidth != measuredWidth || measuredSelecting != selecting {
            measure(rowWidth)
        }
        return geometry?.bubbleFrame ?? .zero
    }

    private func placeFoldedBody(at origin: CGPoint, trailing: Bool, families: inout ChatLoomBubbleFamilies,
                                 extras: inout ChatLoomTextBubble.Extras) -> ChatLoomTextBubble.Text? {
        guard let foldedBody else { return nil }
        var blocks = foldedBody.blocks
        let blockRanges = foldedBody.blockRanges
        families.formUnion(foldedBody.families)
        if let streamWindow {
            let reveals = ChatCompactStreamReveal.blocks(streamWindow, ranges: blockRanges, at: CACurrentMediaTime()).map { reveal in
                reveal.map { ChatLoomDrawnTextReveal(from: $0.from, to: $0.to, duration: $0.duration, restart: $0.restart) }
            }
            for index in blocks.indices where reveals.indices.contains(blocks[index].fold.index) {
                blocks[index].fold.reveal = reveals[blocks[index].fold.index]
            }
        }
        var first: ChatLoomTextBubble.Text?
        for block in blocks {
            let point = origin.offsetBy(dx: 0, dy: block.y)
            guard ChatLoomTextBubble.valid(CGRect(origin: point, size: block.fold.size)) else { return nil }
            let text = ChatLoomTextBubble.Text(block.text, drawingSize: block.text.layoutSize, origin: point, fold: block.fold)
            let suffix: String
            if trailing || first != nil {
                suffix = trailing ? "tx\(block.fold.index)" : "t\(block.fold.index)"
                extras.parts.append(.init(suffix: suffix, text: text))
            } else {
                suffix = "t"
            }
            if first == nil { first = text }
            let runs = ChatLoomDrawnHostText.runs(part: suffix, layout: block.text, origin: point, fold: block.fold)
            extras.textRuns += runs
            extras.regions += runs.map { (region: $0.region, frame: $0.frame) }
        }
        return first
    }

    func textRowLayout(width: CGFloat, textOffset: CGFloat) -> ChatLoomTextBubble? {
        if isList, width.isFinite, width > 0, measuredWidth == width, measuredSelecting != selecting {
            measure(width)
        }
        guard width.isFinite, width > 0, oldWidth == width, measuredWidth == width, let geometry, dateText == nil || date != nil,
              !chatInteraction.isMemberTagPreview,
              let backdrop = isList ? ChatLoomBubbleBackdrop.list(width: width, height: geometry.height)
                : ChatLoomBubbleBackdrop.make(mask: mask.0, insets: mask.1, frame: geometry.bubbleFrame, incoming: isIncoming, presentation: presentation),
              let outgoingFill = ChatLoomOutgoingFill.resolve(outgoing: !isList && !isIncoming, interaction: chatInteraction, presentation: presentation) else { return nil }
        var families: ChatLoomBubbleFamilies = []
        if !foldsBody, richPage == nil, appUpdateLayout == nil {
            if let body {
                guard let used = bodyFamilies(body.host) else { return nil }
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
        if let appUpdate, let appUpdateLayout {
            bodyText = nil
            extras.appUpdate = appUpdate.placement(appUpdateLayout, origin: origin)
            for selectable in appUpdateSelectables(appUpdateLayout) {
                extras.texts.append(ChatLoomDrawnText(frame: selectable.frame.offsetBy(dx: origin.x, dy: origin.y), layout: selectable.block, role: .body))
            }
            if let toggle = appUpdateLayout.toggle {
                extras.anchors.append((id: ChatCompactAppUpdate.toggleAnchor, frame: toggle.offsetBy(dx: origin.x, dy: origin.y)))
            }
        } else if richPage != nil {
            guard let richLayout, let richTheme, let message else { return nil }
            let richOrigin = CGPoint(x: content.minX, y: content.minY + (richStreaming ? 2 : 0))
            var drawn = ChatLoomDrawnChrome(rowItem: self, rowContext: context, width: width, textOffset: textOffset, backdrop: backdrop, content: content, stamp: stamp,
                                            time: nil, edit: nil, state: nil, read: nil, fillMode: fillMode, families: .richDocument)
            var rich = ChatLoomDrawnRichTextContent(theme: richTheme, item: self,
                                                    photo: .init(message: message, account: context.account, copyProtected: message.isCopyProtected(cachedData: chatInteraction.presentation.cachedData)),
                                                    hostsMedia: true, clip: richBleedClip(bubble: geometry.bubbleFrame),
                                                    spoilersRevealed: chatInteraction.presentation.interfaceState.revealedSpoilers.contains(message.id))
            guard rich.map(richLayout, at: richOrigin), rich.hasDrawable else { return nil }
            let unsupported = richLayout.items.compactMap { item -> InstantPageV2UnsupportedItem? in
                if case let .unsupported(unsupported) = item { return unsupported }
                return nil
            }
            if !unsupported.isEmpty, !isList {
                let bands = unsupported.map { $0.layout.cleanTearRect(in: $0.frame) }
                guard let cut = ChatLoomDrawnRichText.tornBackdrop(bands: bands, incoming: leading, bubble: geometry.bubbleFrame, richTop: richOrigin.y) else { return nil }
                extras.rich.append(cut)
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
            if let more = showMoreText {
                let point = CGPoint(x: content.minX, y: richOrigin.y + richLayout.contentSize.height + ChatLoomDrawnRichText.showMoreTopInset)
                guard let frame = drawn.add("rtmore", more.text, at: point) else { return nil }
                if ChatLoomDrawnRichTextShowMore.loading[message.id] != nil,
                   let shimmer = more.mask.flatMap({ ChatLoomDrawnPoll.shimmer("rtmoreShimmer", mask: $0, at: point) }) {
                    guard drawn.element(shimmer) else { return nil }
                }
                drawn.anchor("richtext:showMore", frame)
            }
            if let top = richTrailingTextTop {
                let point = CGPoint(x: content.minX, y: richOrigin.y + top)
                if foldsBody {
                    guard placeFoldedBody(at: point, trailing: true, families: &families, extras: &drawn.extras) != nil else { return nil }
                } else {
                    guard let body, ChatLoomTextBubble.valid(CGRect(origin: point, size: body.host.size)), let used = bodyFamilies(body.host) else { return nil }
                    families.formUnion(used)
                    drawn.extras.parts.append(.init(suffix: "tx", text: .init(body, drawingSize: body.host.size, origin: point)))
                }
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
            extras.textRuns += drawn.extras.textRuns
            if hasRichTrailingText, mayItems, !selectManager.isEmpty {
                var layouts = drawn.extras.texts.filter(\.selectable).map(\.layout)
                layouts += drawn.extras.parts.filter { $0.suffix.hasPrefix("tx") }.map { $0.text.layout }
                selectManager.restoreSelection(for: entry.stableId, in: layouts)
            }
            families.formUnion(drawn.families)
        } else if foldsBody {
            guard let first = placeFoldedBody(at: origin, trailing: false, families: &families, extras: &extras) else { return nil }
            bodyText = first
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
        var chrome = ChatLoomDrawnRowChrome(families: chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat ? [.secret] : [], account: context.account, stamp: stamp)
        let delivery = ChatCompactChrome.Delivery.make(right, stamp: stamp, look: statusLook)
        guard right.sending == nil || delivery?.clock.map({ ChatLoomDrawnRowChrome.valid($0.frame) }) == true,
              right.failed == nil || delivery?.failed.map({ ChatLoomDrawnRowChrome.valid($0.frame) }) == true else { return nil }
        delivery?.append(to: &chrome)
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
                let layout = TelegramTextLayout(LoomCoreTextBackend.Label(effect.emoticon, font: .normal(10)))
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
        if isSharable || self.chrome.source != nil || chatInteraction.showsPinnedMessageSource {
            guard let share = ChatCompactChrome.shareButton(bubble: geometry.bubbleFrame, stamp: stamp, presentation: presentation, scale: presentation.scaleFactor, listWidth: isList ? width : nil, source: self.chrome.source != nil || chatInteraction.showsPinnedMessageSource, leading: !isIncoming && chatInteraction.showsPinnedMessageSource) else { return nil }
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
            guard ChatLoomDrawnRowChrome.addFactCheck(factCheckLayout, frame: rect, into: &chrome) else { return nil }
            chrome.families.insert(.factCheck)
        }
        if let comments = self.chrome.comments {
            if isList {
                guard let frame = listCommentsFrame, chrome.addComments(comments.drawn(bubbleMode: false), frame: frame) else { return nil }
            } else {
                guard chrome.addComments(comments.drawn(bubbleMode: true), bubble: geometry.bubbleFrame, incoming: leading) else { return nil }
            }
        }
        if message?.forwardInfo?.psaType != nil, isList || compactForward?.source.psa == true {
            let icon = presentation.chat.channelInfoPromo(isIncoming, !isList, icons: theme.icons)
            let point: CGPoint
            if let compactForward {
                point = CGPoint(x: geometry.bubbleFrame.width - 20, y: compactForward.origin(authorHeight: self.chrome.header?.height, bubble: geometry.bubbleFrame, incoming: leading).y)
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
        let header = measuredHeader
        let headerInk: ChatCompactChrome.HeaderInk?
        if let header {
            guard let placed = ChatCompactChrome.headerInk(header, frame: geometry.bubbleFrame, content: content,
                                                          verificationHeight: self.chrome.header?.height, statusAuthorWidth: header.author.layoutSize.width) else { return nil }
            headerInk = placed
        } else {
            headerInk = nil
        }
        if let peer = self.chrome.header?.verification, let rect = headerInk?.verification {
            guard ChatLoomTextBubble.valid(rect) else { return nil }
            let color = ChatAuthorVerification.color(incoming: isIncoming, bubbled: isBubbled, presentation: presentation)
            chrome.addVerification(peer, message: message, color: color, frame: rect)
            chrome.regions.append((.verification, rect))
            chrome.families.insert(.authorStatus)
        }
        if let status = header?.status, let rect = headerInk?.status {
            guard ChatCompactRowHelpers.addStatus(status, frame: rect, message: message, to: &chrome) else { return nil }
        }
        families.formUnion(chrome.families)
        if isLoadingStory {
            guard addLoadingStoryPlaceholder(frame: CGRect(origin: origin, size: geometry.contentSize), extras: &extras) else { return nil }
        } else if let mask = shimmerMask {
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
        if let header, let headerInk {
            guard ChatCompactChrome.addHeader(headerInk, badgeRegion: header.badge != nil && chatInteraction.peer is TelegramChannel,
                                              families: &families, to: &extras) else { return nil }
            families.insert(.groups)
        } else {
            families.formUnion(ChatCompactChrome.families(self.chrome.chat))
        }
        if !isList, let compactForward, let message {
            guard compactForward.append(message: message, authorHeight: self.chrome.header?.height, bubble: geometry.bubbleFrame, incoming: leading,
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
            extras.regions.append((.reactions, rect))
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
        if !foldsBody, richPage == nil, families.contains(.richText), let bodyText {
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
        return ChatLoomTextBubble(backdrop: backdrop, body: bodyText,
                                        time: date.flatMap { date in timeFrame.map { .init(date, drawingSize: date.host.size, origin: $0.origin) } }, edit: editText, state: state, read: read,
                                        stamp: stamp, fillMode: fillMode, extras: extras, families: families, chrome: chrome, isList: isList, hidesBody: hidesBody)
    }

    var thinkingStatus: String? {
        guard isThinking, Thread.isMainThread, let status = chatInteraction.mode.customChatContents?.thinkingStatus, !status.isEmpty else { return nil }
        return status
    }

    private var thinkingFont: NSFont {
        textSpans.string.isEmpty ? .italic(presentation.fontSize) : textSpans.face(at: 0)
    }

    func thinkingTick() -> String? {
        thinkingStatus.map { ChatCompactThinkingLine.tick(stableId, status: $0) }
    }

    private func addOriginal(_ layout: WPArticleLayout, frame: CGRect, families: inout ChatLoomBubbleFamilies, extras: inout ChatLoomTextBubble.Extras,
                             chrome: inout ChatLoomDrawnRowChrome) -> Bool {
        guard ChatLoomTextBubble.valid(frame), let text = layout.textLayout, let used = ChatLoomTextBubble.textFamilies(text) else { return false }
        let activity = layout.presentation.activity
        guard let bar = ChatLoomReplyBar(colors: activity, frame: CGRect(x: 0, y: 0, width: 3, height: frame.height)) else { return false }
        extras.boxes.append(ChatLoomTextBubble.Box(frame: frame, color: activity.main.withAlphaComponent(0.1), radius: .cornerRadius, bar: bar))
        let origin = CGPoint(x: frame.minX + layout.contentRect.minX, y: frame.minY + layout.contentRect.minY + ChatLoomDrawnWebpage.textY(layout))
        guard ChatLoomTextBubble.valid(CGRect(origin: origin, size: text.layoutSize)) else { return false }
        chrome.families.formUnion(used)
        chrome.parts.append(ChatLoomTextBubble.Part(suffix: "wpt", text: ChatLoomTextBubble.Text(text, drawingSize: text.layoutSize, origin: origin)))
        families.insert(.webpage)
        return true
    }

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
            chrome.hostedAvatars.append(rect)
        } else {
            chrome.avatars.append((peer: peer, message: message, name: ChatLoomDrawnChromeAvatars.name(peer, message: message), frame: rect))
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
        let verification = header.verification.flatMap { PremiumStatusControl.controlSize($0, false, left: true) }
        guard let ink = ChatCompactChrome.listHeaderInk(
            author: CGRect(x: content.minX, y: ChatCompactRowGeometry.listTopOffset, width: author.layoutSize.width, height: author.layoutSize.height),
            forwardInset: self.chrome.insets.forwardInset, verification: verification, status: header.status?.size,
            badge: header.badge?.layoutSize, badgeBackground: header.badgeBox != nil, boost: header.boost
        ), let nameFrame = add("ln", author, ink.name.origin) else { return false }
        if let peer = header.verification, let rect = ink.verification {
            guard ChatLoomTextBubble.valid(rect) else { return false }
            let color = ChatAuthorVerification.color(incoming: isIncoming, bubbled: isBubbled, presentation: presentation)
            chrome.addVerification(peer, message: message, color: color, frame: rect)
            chrome.regions.append((.verification, rect))
            chrome.families.insert(.authorStatus)
        }
        if let status = header.status, let rect = ink.status {
            guard ChatCompactRowHelpers.addStatus(status, frame: rect, message: message, to: &chrome) else { return false }
        }
        chrome.regions.append((.senderName, nameFrame))
        if let boost = header.boost {
            guard let label = ink.boostLabel else { return false }
            var boostMarks: [ChatLoomTextBubble.Check] = []
            guard ChatCompactChrome.placeBoost(boost, labelOrigin: label.origin, iconFrame: ink.boostIcon,
                                               marks: &boostMarks, add: { add("lbb", $0, $1) }) else { return false }
            chrome.marks += boostMarks
        }
        if let badge = header.badge, let frame = ink.badge {
            if let color = header.badgeBox {
                guard let outline = ink.outline, let radius = ink.radius, ChatLoomTextBubble.valid(outline) else { return false }
                chrome.boxes.append(.init(frame: outline, color: color.withAlphaComponent(0.2), radius: radius, bar: nil))
            }
            guard let badgeFrame = add("lb", badge, frame.origin) else { return false }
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
            return ChatMessageAccessibility(kind: kind, isIncoming: incoming, authorName: message.author?.displayTitle, announceAuthor: false, caption: nil, timestamp: nil, status: .none, forward: forward)
        }
        let status: ChatMessageAccessibility.Status = incoming ? .none : isFailed ? .failed : sending ? .sending : .sent(read: isRead, played: nil)
        let selected = chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(message.id) }
        return ChatMessageAccessibility(kind: kind, isIncoming: incoming, authorName: message.author?.displayTitle, announceAuthor: false,
                                        caption: ChatMessageAccessibility.caption(for: message, kind: kind), timestamp: message.timestamp, status: status, forward: forward, isSelected: selected)
    }

    override var accessibilityLabel: String? { isLoadingStory ? L.messages.replyLoadingLoading : accessibility(details: false)?.spoken.label }
    override var accessibilityValue: String? {
        guard let value = accessibility(details: true)?.spoken.value else { return nil }
        return ([value] + [visibilityTitle, chrome.channel?.viewsTooltip].compactMap { $0 }).joined(separator: "\n")
    }

    override var accessibilityHelp: String? {
        guard let message else { return nil }
        return ChatMessageAccessibility(kind: ChatMessageAccessibility.kind(for: message), isIncoming: true, authorName: nil, announceAuthor: false,
                                        caption: nil, timestamp: nil, status: .none, isSelected: chatInteraction.presentation.selectionState.map { $0.selectedIds.contains(message.id) }).spoken.help
    }

    override func accessibilityPerformPress() -> Bool {
        guard chatInteraction.presentation.selectionState != nil, isSelectable else { return false }
        toggleSelect()
        return true
    }

    override var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        guard let message, chatInteraction.presentation.selectionState == nil else { return nil }
        guard ChatMessageEligibility.allowsPrivateReply(message, accountPeerId: context.peerId) else { return [] }
        guard chatInteraction.presentation.canReplyInRestrictedMode, !chatInteraction.isLogInteraction else { return [] }
        return [NSAccessibilityCustomAction(name: L.voiceOver.messageContextReply, handler: { [weak self] in
            self?.replyAction() ?? false
        })]
    }
}

extension TelegramTextLayout {
    func blockMask(color: NSColor) -> CGImage? {
        let text = label.string as NSString
        let visible = lines.filter { $0.range.length != 1 || text.character(at: $0.range.location) != 10 }
        let rects = LoomSelectionShape.lineRects(visible.map { ($0.frame, $0.flush) }, width: size.width, join: 10, padding: (5, 3, 2))
        return LoomSelectionShape.blockImage(rects, color: color.cgColor, scale: System.backingScale, space: deviceColorSpace, outerRadius: rects.count == 1 ? rects[0].height / 2 : 10, innerRadius: .cornerRadius, flipped: false)?.image
    }
}

extension ChatCompactChrome.Header {
    func truncatedAuthor(width: CGFloat) -> ChatHostSelectableText {
        let width = max(1, width)
        guard author.layoutSize.width > width, let spans = author.spans else { return author }
        return ChatHostSelectableText(spans, width: width, lines: 1, mode: .textView, interactions: author.interactions) ?? author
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
        return richStreaming ? RichDraftRevealProgress() : nil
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
        measuredLayoutCache = nil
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
        measuredLayoutCache = nil
        _ = instantPageStreamRevealCursors.modify { values in
            var updated = values
            updated.removeValue(forKey: stableId)
            return updated
        }
    }
}

extension ChatCompactTextItem: ChatDrawnRichDocumentRow, ChatDrawnRichTextRow {
    var richDocumentLayout: InstantPageV2Layout { richLayout ?? InstantPageV2Layout(contentSize: .zero, items: [], detailsIndices: []) }
    var richDocumentDownload: AutomaticMediaDownloadSettings { entry.additionalData.automaticDownload.settings }
    var richDocumentAutoplay: AutoplayMediaPreferences { entry.autoplayMedia }
    var richDocumentMediaCorners: LoomImageOptions? { isList ? nil : messageBubbleCorners(incoming: leading, neighbors: neighbors, inset: 1) }
    var richDocumentBubbled: Bool { !isList }
}


extension ChatCompactTextItem: HostedRowPreviewItem {
    var mountsOrdinaryPreviewDirectly: Bool { isPreview && newsMayItems == nil }

    func mountPreview(in frame: CGRect) -> (any HostedRowPreviewMount)? {
        guard mountsOrdinaryPreviewDirectly else { return nil }
        return ChatDirectPreviewMount(item: self, frame: frame)
    }
}
