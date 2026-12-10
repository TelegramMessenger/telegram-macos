import Cocoa
import InstantPageRendering
import AppAnalytics
import HostedRows
import InAppSettings
import TGUIKit
import TelegramContext
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatUI
import ChannelAdminUI
import WalletContext
import WalletUI
import ChatListUI
import EntertainmentUI
import MonetizationUI
import PeerModerationUI
import SelectPeersUI
import ShareUI
import TelegramUtils
import TranslateUI
import TelegramTheme
import TelegramMediaUtils
import ChatHistoryModel

extension inAppLink: ChatHistoryInAppLinkValue {
    var chatHistoryInAppLink: ChatHistoryInAppLink {
        return mapChatHistoryInAppLink(self)
    }
}

extension ReactionsWindowController: @retroactive ChatHistoryReactionsWindow {
    public func showChatHistoryReactions(_ initialView: NSView & StickerFramesCollector) {
        self.show(initialView)
    }
}

extension ForwardMessagesObject: @retroactive ChatHistoryForwardMessagesObject {
    public func chatHistoryPerform(to peerIds: [PeerId], threadId: Int64?) -> Signal<Never, String> {
        return self.perform(to: peerIds, threadId: threadId)
    }

    public func chatHistoryPerformObserved(to peerId: PeerId, threadId: Int64?) -> Signal<ChatHistoryForwardResult, String> {
        return self.performObserved(to: peerId, threadId: threadId) |> map { result in
            switch result {
            case .draftPrepared: return .draftPrepared
            case .destinationReady: return .destinationReady
            case .accepted: return .accepted
            case .partiallyAccepted: return .partiallyAccepted
            case .rejected: return .rejected
            case .acceptanceUnknown: return .acceptanceUnknown
            case .sourceUnavailable: return .sourceUnavailable
            case .targetUnavailable: return .targetUnavailable
            case .restricted: return .restricted
            case .completionUnknown: return .completionUnknown
            }
        }
    }
}

extension AntiSpamBotConfiguration: @retroactive ChatHistoryAntiSpamBotConfiguration {

}

private func mapChatHistoryInAppLink(_ link: inAppLink) -> ChatHistoryInAppLink {
    switch link {
    case let .external(link, confirm):
        return .external(link: link, confirm)
    case let .followResolvedName(link, username, postId, forceProfile, context, action, callback):
        return .followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action, callback: callback)
    case let .comments(link, username, context, threadId, commentId):
        return .comments(link: link, username: username, context: context, threadId: threadId, commentId: commentId)
    case .botInvite:
        return .botInvite
    case let .joinchat(link, hash, context, callback):
        return .joinchat(link: link, hash, context: context, callback: callback)
    case let .wallpaper(link, context, preview):
        return .wallpaper(link: link, context: context, preview: preview)
    case let .folder(link, slug, context):
        return .folder(link: link, slug: slug, context: context)
    case let .story(link, username, storyId, messageId, context):
        return .story(link: link, username: username, storyId: storyId, messageId: messageId, context: context)
    case let .boost(link, username, context):
        return .boost(link: link, username: username, context: context)
    default:
        return .other
    }
}

private func mapChatHistoryEmojiSelectedItem(_ item: ChatHistoryEmojiSelectedItem) -> EmojiesSectionRowItem.SelectedItem {
    let source: EmojiesSectionRowItem.SelectedItem.Source
    switch item.source {
    case let .builtin(emoji):
        source = .builtin(emoji)
    case let .custom(fileId):
        source = .custom(fileId)
    }
    let type: EmojiesSectionRowItem.SelectedItem.Selection
    switch item.type {
    case .normal:
        type = .normal
    case .transparent:
        type = .transparent
    }
    return .init(source: source, type: type)
}

private func makeChatHistoryWalletHooks() -> Any? {
    if #available(macOS 10.15, *) {
        return ChatHistoryWalletHooks(withWalletAvailability: { context, completion in
            (context as! AccountContext).withWalletAvailability(completion)
        }, walletContext: { context in
            return (context as! AccountContext).walletContext
        }, makeWalletTransactionController: { context, walletContext, data, timestamp, decryptComment in
            guard let context = context as? AccountContext, let walletContext = walletContext as? WalletContext else { return nil }
            let transaction = chatWalletTransaction(walletContext, data: data, timestamp: timestamp)
            return WalletTransactionController(context: context, walletContext: walletContext, subject: .transaction(transaction),
                                               origin: .chat, decryptCommentOnOpen: decryptComment)
        }, makeCardView: { frame in
            return WalletChatCardView(frame: frame)
        }, resolveTonAddress: { context, walletContext, address in
            return walletTonAddressActions(context: context as! AccountContext, walletContext: walletContext as! WalletContext, address: address)
            |> map { actions in
                actions.map { ChatWalletTonAddress(owner: $0.owner, send: $0.send, openExplorer: $0.openExplorer) }
            }
        })
    } else {
        return nil
    }
}

@available(macOS 10.15, *)
private func chatWalletTransaction(_ walletContext: WalletContext, data: ChatServicePayloads.WalletTransferData, timestamp: Int32) -> WalletContext.Transaction {
    let isLogicalTimeId = !data.transactionId.isEmpty && data.transactionId.allSatisfy(\.isNumber)
    let pendingPresentationId = data.operationId.map { "pending:\($0)" }
    let pendingTransactionId = data.pendingTransactionId.flatMap { $0.isEmpty ? nil : $0 }
    if let current = walletContext.stateValue.transactions.items.first(where: { candidate in
        if let pendingPresentationId, candidate.presentationId == pendingPresentationId {
            return true
        }
        if let pendingTransactionId, walletTransactionHashMatches(candidate.transactionHash, pendingTransactionId) {
            return true
        }
        guard !data.transactionId.isEmpty else {
            return false
        }
        return candidate.id == data.transactionId || walletTransactionHashMatches(candidate.transactionHash, data.transactionId) || (isLogicalTimeId && candidate.logicalTime == data.transactionId)
    }) {
        return current
    }
    let peer: WalletContext.Transaction.Peer
    if let enginePeer = data.peer, enginePeer.id.namespace == Namespaces.Peer.CloudUser, !enginePeer.id.isTelegramNotifications {
        peer = .user(enginePeer, address: data.peerAddress, domain: nil)
    } else if !data.peerAddress.isEmpty {
        peer = .address(data.peerAddress, domain: nil)
    } else {
        peer = .unsupported
    }
    if let operationId = data.operationId, !data.isIncoming {
        return WalletContext.Transaction(
            id: "pending:\(operationId)",
            logicalTime: "0",
            timestamp: timestamp,
            direction: .outgoing,
            amount: -data.amount,
            fee: 0,
            peer: peer,
            comment: data.comment,
            commentEncrypted: data.commentEncrypted,
            status: .pending
        )
    }
    let logicalTime = data.transactionId.split(separator: ":", maxSplits: 1).first.map(String.init) ?? data.transactionId
    return WalletContext.Transaction(
        id: data.transactionId,
        logicalTime: logicalTime,
        timestamp: timestamp,
        direction: data.isIncoming ? .incoming : .outgoing,
        amount: data.amount,
        fee: 0,
        peer: peer,
        comment: data.comment,
        commentEncrypted: data.commentEncrypted
    )
}

@available(macOS 10.15, *)
private func chatWalletTransferSnapshot(_ state: WalletContext.State) -> ChatWalletTransferSnapshot {
    return ChatWalletTransferSnapshot(transactions: state.transactions.items.map { transaction in
        let status: ChatWalletTransferSnapshot.TransactionStatus
        switch transaction.status {
        case .pending:
            status = .pending
        case .completed:
            status = .completed
        case .failed:
            status = .failed
        }
        return ChatWalletTransferSnapshot.Transaction(
            id: transaction.id,
            presentationId: transaction.presentationId,
            transactionHash: transaction.transactionHash,
            isOutgoingTransfer: transaction.direction == .outgoing && transaction.collectible == nil && transaction.kind == .transfer,
            status: status
        )
    }, pendingTransfers: state.pendingTransfers.map { pending in
        let status: ChatWalletTransferSnapshot.PendingStatus
        switch pending.status {
        case .broadcasting:
            status = .broadcasting
        case .pending:
            status = .pending
        case .submissionUnknown:
            status = .submissionUnknown
        case .confirmed:
            status = .confirmed
        }
        return ChatWalletTransferSnapshot.PendingTransfer(id: pending.id, transactionHash: pending.transactionHash, isCollectible: pending.collectibleAddress != nil, status: status)
    })
}

@available(macOS 10.15, *)
extension WalletContext: @retroactive ChatWalletContext {
    public func openChatTonConnectRequest(sessionId: Int64, messageId: MessageId) {
        self.openTonConnectRequest(sessionId: sessionId, messageId: messageId)
    }

    public var chatFiatRate: ChatWalletFiatRate? {
        let fiat = self.stateValue.fiat
        guard let rate = fiat.rates.currentValue?[fiat.selectedCurrency] else {
            return nil
        }
        return ChatWalletFiatRate(unitsPerGram: rate.unitsPerGram, currencySymbol: fiat.selectedCurrency.symbol)
    }

    public var chatFiatRateState: Signal<ChatWalletFiatRate?, NoError> {
        return self.state
        |> map { state -> ChatWalletFiatRate? in
            guard let rate = state.fiat.selectedRate else {
                return nil
            }
            return ChatWalletFiatRate(unitsPerGram: rate.unitsPerGram, currencySymbol: state.fiat.selectedCurrency.symbol)
        }
        |> distinctUntilChanged
    }

    public var chatTransferSnapshot: ChatWalletTransferSnapshot {
        return chatWalletTransferSnapshot(self.stateValue)
    }

    public var chatTransferState: Signal<ChatWalletTransferSnapshot, NoError> {
        return self.state |> map { chatWalletTransferSnapshot($0) }
    }
}

func installChatHistoryUIHooks() {
    var hooks = ChatHistoryUIHooks(peerInfoLink: { link, peerId, action, openChat, postId, callback in
        return inAppLink.peerInfo(link: link, peerId: peerId, action: action, openChat: openChat, postId: postId, callback: callback)
    }, followResolvedNameLink: { link, username, postId, forceProfile, context, action, callback in
        return inAppLink.followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context as! AccountContext, action: action, callback: callback)
    }, botCommandLink: { command, callback in
        return inAppLink.botCommand(command, callback)
    }, codeLink: { code, callback in
        return inAppLink.code(code, callback)
    }, hashtagLink: { hashtag, callback in
        return inAppLink.hashtag(hashtag, callback)
    }, externalLink: { link, confirm in
        return inAppLink.external(link: link, confirm)
    }, giftLink: { link, slug, context in
        return inAppLink.gift(link: link, slug: slug, context: context as! AccountContext)
    }, inAppLink: { url, context, peerId, messageId, openInfo, hashtag, command, applyProxy, confirm in
        return inApp(for: url, context: context as? AccountContext, peerId: peerId, messageId: messageId, openInfo: openInfo, hashtag: hashtag, command: command, applyProxy: applyProxy, confirm: confirm)
    }, executeLink: { link in
        if case let .external(url, _) = link as! inAppLink {
            ChatAgentHooks.shared.observe?(nil, "", .linkOpened(url: url))
        }
        execute(inapp: link as! inAppLink)
    }, detectLinks: { string, type, onlyInApp, context, color, openInfo, hashtag, command, applyProxy, dotInMention in
        string.detectLinks(type: type, onlyInApp: onlyInApp, context: context as? AccountContext, color: color, openInfo: openInfo, hashtag: hashtag, command: command, applyProxy: applyProxy, dotInMention: dotInMention)
    }, copyContextText: { type in
        return copyContextText(from: type)
    }, applyCodeSyntax: { string, range, language, message, isIncoming, bubbled, isDark, textColor, fontSize, codeSyntaxData, loadCodeSyntax in
        if let language, let language = CodeSyntax.language(language),
           range.location >= 0, range.length > 0, range.length <= 64 * 1024,
           range.location <= string.length, range.length <= string.length - range.location {

            let themeKeys = generateSyntaxThemeParams(theme, bubbled: bubbled, isIncoming: isIncoming)

            let code = string.attributedSubstring(from: range).string
            let theme = SyntaxterTheme(dark: isDark, textColor: textColor, textFont: .code(fontSize), italicFont: .italicMonospace(fontSize), mediumFont: .semiboldMonospace(fontSize), themeKeys: themeKeys)
            var cachedData: CodeSyntaxResult? = nil

            if let messageId = message?.id {
                cachedData = codeSyntaxData[.init(messageId: messageId, range: range, language: language, code: code, theme: theme)]
            } else {
                cachedData = .init(resut: CodeSyntax.cachedSyntax(code: code, language: language, theme: theme))
            }

            if let resut = cachedData?.resut {
                CodeSyntax.apply(resut, to: string, offset: range.location)
            }
            if let messageId = message?.id {
                DispatchQueue.main.async {
                    loadCodeSyntax(messageId, range, code, language, theme)
                }
            }
        }
    },
    generateSyntaxThemeParams: generateSyntaxThemeParams(_:bubbled:isIncoming:),
    makeShareMessageModal: { context, message in
        return ShareModalController(ShareMessageObject(context as! AccountContext, message))
    }, makeShareGroupedMessagesModal: { context, message, messages in
        return ShareModalController(ShareMessageObject(context as! AccountContext, message, messages))
    }, pushReactionPeerInfo: { navigation, context, peerId, messageId in
        PeerInfoController.push(navigation: navigation, context: context as! AccountContext, peerId: peerId, source: .reaction(messageId))
    }, pushEditPeerInfo: { navigation, context, peerId in
        PeerInfoController.push(navigation: navigation, context: context as! AccountContext, peerId: peerId, initialState: .Edit)
    }, openTopic: { threadId, peerId, context, messageId in
        return ForumUI.openTopic(threadId, peerId: peerId, context: context as! AccountContext, messageId: messageId, animated: true, addition: true)
    }, makeChannelParticipantController: { context, peerId, participant in
        return ChannelParticipantController(context: context, peerId: peerId, participant: participant)
    },
    participantModerationMenuItems: channelParticipantModerationMenuItems(context:channel:member:participant:),
    makeFragmentAdsInfoController: { context, message, interactions in
        return FragmentAdsInfoController(context: context, message: message, interactions: interactions)
    }, makeRichMessageTranslateModal: { context, from, toLang, text, entities, messageId, richMessagePage, onToneChanged, translateEntireChat in
        return TranslateModalController(context: context as! AccountContext, from: from, toLang: toLang, text: text, entities: entities, canBreak: true, messageId: messageId, isRichMessage: true, richMessagePage: richMessagePage, dismissOnly: true, onToneChanged: onToneChanged, translateEntireChat: translateEntireChat)
    }, makePollTranslateModal: { context, from, toLang, text, entities, messageId, onToneChanged, translateEntireChat in
        return TranslateModalController(context: context as! AccountContext, from: from, toLang: toLang, text: text, entities: entities, canBreak: false, messageId: messageId, dismissOnly: true, onToneChanged: onToneChanged, translateEntireChat: translateEntireChat)
    }, makeMessageTranslateModal: { context, from, toLang, text, entities, messageId, onToneChanged, translateEntireChat in
        return TranslateModalController(context: context as! AccountContext, from: from, toLang: toLang, text: text, entities: entities, messageId: messageId, dismissOnly: true, onToneChanged: onToneChanged, translateEntireChat: translateEntireChat)
    }, makeSelectedTextTranslateModal: { context, from, toLang, text, entities, onToneChanged, translateEntireChat in
        return TranslateModalController(context: context as! AccountContext, from: from, toLang: toLang, text: text, entities: entities, dismissOnly: true, onToneChanged: onToneChanged, translateEntireChat: translateEntireChat)
    }, makeTranscriptionTranslateModal: { context, from, toLang, text, messageId, onToneChanged, translateEntireChat in
        return TranslateModalController(context: context as! AccountContext, from: from, toLang: toLang, text: text, messageId: messageId, dismissOnly: true, onToneChanged: onToneChanged, translateEntireChat: translateEntireChat)
    },
    communityFilterCategories: communityFilterCategories(account:),
    chatListFilterPredicate: chatListFilterPredicate(for:communityCategories:),
    chatListFilterIsAllChats: { filter in
        return filter.isAllChats
    }, forumChatListItems: { peerId, account in
        return chatListViewForLocation(chatListLocation: .forum(peerId: peerId), location: .Initial(100, nil), filter: nil, account: account) |> filter {
            !$0.list.isLoading
        } |> map {
            $0.list.items
        }
    }, makeDownloadSearch: { context in
        context.bindings.mainViewController.makeDownloadSearch()
    }, folderEmoticonDrawable: { emoticon in
        return emoticon.drawable
    }, makeForwardMessagesObject: { context, messages, album, getMessages in
        return ForwardMessagesObject(context as! AccountContext, messages: messages, album: album, getMessages: getMessages)
    },
    antiSpamBotConfiguration: AntiSpamBotConfiguration.with(appConfiguration:),
    checkForUpdates: {
        (NSApp.delegate as? AppDelegate)?.checkForUpdates("")
    }, navigateToScheduledChat: { navigation, context, chatLocation in
        navigateToChat(navigation: navigation, context: context as! AccountContext, chatLocation: chatLocation, mode: .scheduled)
    }, messageNewReactions: { message, reaction, isTags in
        return message.newReactions(with: reaction, isTags: isTags)
    }, makeReactionsWindow: { context, peerId, selectedItems, orderedTags, react, reactLarge in
        return ReactionsWindowController(context as! AccountContext, peerId: peerId, selectedItems: selectedItems.map(mapChatHistoryEmojiSelectedItem), react: react, reactLarge: reactLarge, orderedTags: orderedTags)
    }, currencyAmount: { context, amount, comission in
        return (context as! AccountContext).amount(amount: amount, comission: comission)
    }, currentCountriesConfiguration: { context in
        return (context as! AccountContext).currentCountriesConfiguration
    }, reactionSettings: { context in
        return (context as! AccountContext).reactionSettings
    }, chatListFilterTitle: { filter in
        return filter.title
    }, emptyChatControllerType: {
        return EmptyChatViewController.self
    }, wallet: makeChatHistoryWalletHooks(), richText: ChatHistoryUIHooks.makeRichTextHooks())
    hooks.makeShareMessagesModalWithContext = { context, message, groupedMessages, analyticsContext in
        let journey = AnalyticsShareJourney(context: analyticsContext, entry: groupedMessages == nil ? .messageAction : .albumAction)
        guard let controller = ShareModalController(ShareMessageObject(context.concrete, message, groupedMessages ?? []), analyticsContext: analyticsContext, shareJourney: journey) else {
            journey.discard()
            return nil
        }
        return controller
    }
    hooks.makeForwardMessagesObjectWithContext = { context, messages, album, getMessages, analyticsContext in
        return ForwardMessagesObject(context.concrete, messages: messages, album: album, getMessages: getMessages, analyticsContext: analyticsContext)
    }
    hooks.pushReactionPeerInfoWithContext = { navigation, context, peerId, messageId, analyticsContext in
        PeerInfoController.push(navigation: navigation, context: context.concrete, peerId: peerId, source: .reaction(messageId), analyticsContext: analyticsContext)
    }
    hooks.makeChannelParticipantControllerWithContext = { context, peerId, participant, analyticsContext in
        return ChannelParticipantController(context: context, peerId: peerId, participant: participant, analyticsContext: analyticsContext)
    }
    hooks.makeTranslateModalWithContext = { context, from, toLang, text, entities, source, onToneChanged, translateEntireChat, analyticsContext in
        switch source {
        case let .richMessage(id, page):
            return TranslateModalController(context: context.concrete, from: from, toLang: toLang, text: text, entities: entities, canBreak: true, messageId: id, isRichMessage: true, richMessagePage: page, dismissOnly: true, onToneChanged: onToneChanged, translateEntireChat: translateEntireChat, analyticsContext: analyticsContext)
        case let .poll(id):
            return TranslateModalController(context: context.concrete, from: from, toLang: toLang, text: text, entities: entities, canBreak: false, messageId: id, dismissOnly: true, onToneChanged: onToneChanged, translateEntireChat: translateEntireChat, analyticsContext: analyticsContext)
        case let .message(id):
            return TranslateModalController(context: context.concrete, from: from, toLang: toLang, text: text, entities: entities, messageId: id, dismissOnly: true, onToneChanged: onToneChanged, translateEntireChat: translateEntireChat, analyticsContext: analyticsContext)
        case .selectedText:
            return TranslateModalController(context: context.concrete, from: from, toLang: toLang, text: text, entities: entities, dismissOnly: true, onToneChanged: onToneChanged, translateEntireChat: translateEntireChat, analyticsContext: analyticsContext)
        case let .transcription(id):
            return TranslateModalController(context: context.concrete, from: from, toLang: toLang, text: text, messageId: id, dismissOnly: true, onToneChanged: onToneChanged, translateEntireChat: translateEntireChat, analyticsContext: analyticsContext)
        }
    }
    hooks.executeLinkWithContext = { link, analyticsContext in
        if case let .external(url, _) = link as! inAppLink {
            ChatAgentHooks.shared.observe?(nil, "", .linkOpened(url: url))
        }
        execute(inapp: link as! inAppLink, analyticsContext: analyticsContext)
    }
    hooks.executeTrackedMessageLink = { value, report in
        executeTrackedFeedMessageLink(value, report: report)
    }
    ChatHistoryUIHooks.install(hooks)
    var moderationHooks = PeerModerationHooks()
    moderationHooks.makeChatController = { context, peerId in
        return ChatController(context: context as! AccountContext, chatLocation: .peer(peerId))
    }
    moderationHooks.makeTagPreviewItem = { width, context, peer, tag, rankType, previewMessage, presentation, getGradientOffsetRect in
        let groupPeerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0))
        let groupPeer = TelegramGroup(id: groupPeerId, title: "", photo: [], participantCount: 0, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)

        let chatInteraction = ChatInteraction(chatLocation: .peer(groupPeerId), context: context, isLogInteraction: true, disableSelectAbility: true)
        chatInteraction.inheritedAnalyticsContext = Analytics.shared.unresolvedContext()
        chatInteraction.isMemberTagPreview = true
        chatInteraction.getGradientOffsetRect = getGradientOffsetRect

        let fromUser = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(peer.id.id._internalGetInt64Value() % 7 * 100)), accessHash: nil, firstName: peer.compactDisplayTitle, lastName: "", username: nil, phone: nil, photo: peer.profileImageRepresentations, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: peer.emojiStatus, usernames: [], storiesHidden: nil, nameColor: peer.nameColor, backgroundEmojiId: peer.backgroundEmojiId, profileColor: peer.profileColor, profileBackgroundEmojiId: peer.profileBackgroundEmojiId, subscriberCount: nil, verificationIconFileId: nil)

        let rank = tag.isEmpty ? nil : tag
        let badgeType: AdminBadgeType
        switch rankType {
        case .none:
            badgeType = .none
        case .admin:
            badgeType = .admin
        case .owner:
            badgeType = .owner
        }

        let message = Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: groupPeerId, namespace: 0, id: 0), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: 60 * 22 + 60 * 60 * 18, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser, text: previewMessage, attributes: [], media: [], peers: SimpleDictionary([fromUser.id: fromUser, groupPeerId: groupPeer]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])

        let entry: ChatHistoryEntry = .MessageEntry(message, MessageIndex(message), true, presentation.bubbled ? .bubble : .list, .Full(rank: rank, rankType: rank != nil ? badgeType : .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))

        return ChatMessagePreview.makeRow(CGSize(width: width + 40, height: 0), entry: entry, interaction: chatInteraction, presentation: presentation)
    }
    moderationHooks.updateTagPreviewBackground = { view, rotated in
        ChatMessagePreview.updateBackground(view, animated: false, rotated: rotated)
    }
    moderationHooks.selectAddMembers = { context, title in
        selectModalPeers(window: context.window, context: context, title: title, settings: [.contacts, .remote, .excludeBots])
    }
    moderationHooks.selectSearchChannelMember = { context, peerId, manager, title, makeContextMenuItems in
        let behavior = SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: manager, limit: 1, settings: [])
        behavior.contextMenuItems = { [weak behavior] peer, closeSearch in
            return makeContextMenuItems(peer, closeSearch, behavior?.participants[peer.id])
        }
        return selectModalPeers(window: context.window, context: context, title: title, behavior: behavior) |> deliverOnMainQueue |> map { $0.first }
    }
    moderationHooks.selectBlocklistMember = { context, peerId, manager, title, confirmation in
        let behavior = SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: manager, limit: 1)
        return selectModalPeers(window: context.window, context: context, title: title, limit: 1, behavior: behavior, confirmation: { peerIds in
            guard let selected = peerIds.first else { return .single(true) }
            return confirmation(selected, behavior.participants[selected])
        }) |> map { $0.first }
    }
    moderationHooks.selectPermissionExceptionMember = { context, peerId, title, confirmation in
        let behavior = peerId.namespace == Namespaces.Peer.CloudGroup ? SelectGroupMembersBehavior(peerId: peerId, limit: 1) : SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: context.peerChannelMemberCategoriesContextsManager, limit: 1)
        return selectModalPeers(window: context.window, context: context, title: title, limit: 1, behavior: behavior, confirmation: { peerIds in
            guard let selected = peerIds.first else { return .single(true) }
            return confirmation(selected, behavior.participants[selected])
        }) |> map { peerIds in
            guard let memberId = peerIds.first else { return nil }
            if let participant = behavior.participants[memberId] {
                return participant
            } else if let temporary = behavior.result[memberId] {
                return RenderedChannelParticipant(participant: .member(id: memberId, invitedAt: 0, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: .init(temporary.peer), peers: [memberId: .init(temporary.peer)], presences: temporary.presence != nil ? [memberId: temporary.presence!] : [:])
            }
            return nil
        }
    }
    PeerModerationHooks.install(moderationHooks)
}

@available(macOS 10.15, *)
extension WalletChatCardView: @retroactive ChatWalletCardView {}
