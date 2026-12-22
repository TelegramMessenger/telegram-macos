import Cocoa
import InstantPageRendering
import AppAnalytics
import LoomAppKit; import FoundationUtils
import LoomUI
import SceneEffects
import TelegramContext
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatUI
import FeatureScreensUI
import WalletContext
import WalletUI
import ChatListUI
import EntertainmentUI
import StatisticsUI
import PeerModerationUI
import TelegramCoreBackend
import TelegramUtils
import TelegramTheme
import TelegramMedia
import ChatHistoryModel
import InputDataUI

extension inAppLink: ChatHistoryInAppLinkValue {
    var chatHistoryInAppLink: ChatHistoryInAppLink {
        switch self {
        case let .external(url, confirm): return .external(link: url, confirm)
        case let .followResolvedName(url, username, postId, forceProfile, context, action, callback):
            return .followResolvedName(link: url, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action, callback: callback)
        case let .botInvite(url, _, _, _): return .botInvite(link: url)
        case let .joinchat(url, _, _, _): return .joinchat(link: url)
        case let .wallpaper(url, context, preview): return .wallpaper(link: url, context: context, preview: preview)
        case let .theme(url, _, _), let .instantView(url, _, _): return .preview(link: url)
        case .comments: return .comments
        case .folder: return .folder
        case .story: return .story
        case .boost: return .boost
        default: return .other
        }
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

extension EmojiesSectionRowItem.SelectedItem {
    init(source: ChatEmojiSelection.Source, style: ChatEmojiSelection.Style) {
        let nativeSource: Source
        switch source {
        case let .builtin(emoji):
            nativeSource = .builtin(emoji)
        case let .custom(fileId):
            nativeSource = .custom(fileId)
        }
        let nativeStyle: Selection = switch style {
        case .normal: .normal
        case .transparent: .transparent
        }
        self.init(source: nativeSource, type: nativeStyle)
    }
}

private func makeChatHistoryWalletHooks() -> Any? {
    if #available(macOS 10.15, *) {
        return ChatHistoryWalletHooks(withWalletAvailability: { context, completion in
            (context as! AccountContext).withWalletAvailability(completion)
        }, walletContext: { context in
            return (context as! AccountContext).walletContext
        }, showWalletTransaction: { context, walletContext, data, timestamp, decryptComment, source in
            guard let context = context as? AccountContext, let walletContext = walletContext as? WalletContext else { return }
            let transaction = chatWalletTransaction(walletContext, data: data, timestamp: timestamp)
            LoomScreens.present("wallet.transaction", context: context, state: ["fromChat": true, "decrypt": .bool(decryptComment)],
                                native: ["wallet": walletContext, "subject": WalletTransactionSubject.transaction(transaction)], source: source)
        }, makeCardView: { frame in
            return WalletChatCardView(frame: frame)
        }, resolveTonAddress: { context, walletContext, address in
            return walletTonAddressActions(context: context, environment: makeAppWalletUIEnvironment(context.concrete), walletContext: walletContext as! WalletContext, address: address)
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
    let pendingId = data.isIncoming ? nil : pendingPresentationId
    let logicalTime = data.transactionId.split(separator: ":", maxSplits: 1).first.map(String.init) ?? data.transactionId
    return WalletContext.Transaction(
        id: pendingId ?? data.transactionId,
        logicalTime: pendingId == nil ? logicalTime : "0",
        timestamp: timestamp,
        direction: data.isIncoming ? .incoming : .outgoing,
        amount: pendingId == nil ? data.amount : -data.amount,
        fee: 0,
        peer: peer,
        comment: data.comment,
        commentEncrypted: data.commentEncrypted,
        status: pendingId == nil ? .completed : .pending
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
private func chatWalletFiatRate(_ state: WalletContext.State) -> ChatWalletFiatRate? {
    state.fiat.selectedRate.map { ChatWalletFiatRate(unitsPerGram: $0.unitsPerGram, currencySymbol: state.fiat.selectedCurrency.symbol) }
}

@available(macOS 10.15, *)
extension WalletContext: @retroactive ChatWalletContext {
    public func openChatTonConnectRequest(sessionId: Int64, messageId: MessageId) {
        self.openTonConnectRequest(sessionId: sessionId, messageId: messageId)
    }

    public var chatFiatRate: ChatWalletFiatRate? {
        chatWalletFiatRate(stateValue)
    }

    public var chatFiatRateState: Signal<ChatWalletFiatRate?, NoError> {
        state |> map(chatWalletFiatRate) |> distinctUntilChanged
    }

    public var chatTransferSnapshot: ChatWalletTransferSnapshot {
        return chatWalletTransferSnapshot(self.stateValue)
    }

    public var chatTransferState: Signal<ChatWalletTransferSnapshot, NoError> {
        return self.state |> map { chatWalletTransferSnapshot($0) }
    }
}

func installChatHistoryUIHooks() {
    var hooks = ChatHistoryUIHooks(peerInfoLink: inAppLink.peerInfo, followResolvedNameLink: { link, username, postId, forceProfile, context, action, callback in
        return inAppLink.followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context as! AccountContext, action: action, callback: callback)
    }, botCommandLink: inAppLink.botCommand, codeLink: inAppLink.code, hashtagLink: inAppLink.hashtag, externalLink: inAppLink.external, giftLink: { link, slug, context in
        return inAppLink.gift(link: link, slug: slug, context: context as! AccountContext)
    }, inAppLink: { url, context, peerId, messageId, openInfo, hashtag, command, applyProxy, confirm in
        return inApp(for: url, context: context as? AccountContext, peerId: peerId, messageId: messageId, openInfo: openInfo, hashtag: hashtag, command: command, applyProxy: applyProxy, confirm: confirm)
    }, executeLink: { link, analyticsContext in
        if case let .external(url, _) = link as! inAppLink {
            ChatAgentHooks.shared.observe?(nil, "", .linkOpened(url: url))
        }
        execute(inapp: link as! inAppLink, analyticsContext: analyticsContext)
    }, copyContextText: copyContextText, codeSyntax: { text, range, language, message, isIncoming, bubbled, isDark, textColor, fontSize, codeSyntaxData, loadCodeSyntax in
        let length = (text as NSString).length
        guard let language, let language = CodeSyntax.language(language),
              range.location >= 0, range.length > 0, range.length <= 64 * 1024,
              range.location <= length, range.length <= length - range.location else { return [] }
        let themeKeys = generateSyntaxThemeParams(theme, bubbled: bubbled, isIncoming: isIncoming)
        let code = (text as NSString).substring(with: range)
        let theme = SyntaxterTheme(dark: isDark, textColor: textColor, textFont: .code(fontSize), italicFont: .italicMonospace(fontSize), mediumFont: .semiboldMonospace(fontSize), themeKeys: themeKeys)
        let cachedData: CodeSyntaxResult?
        if let messageId = message?.id {
            let key = CodeSyntaxKey(messageId: messageId, range: range, language: language, code: code, theme: .init(dark: theme.dark, textColor: theme.textColor.argb, textFont: .init(name: theme.textFont.fontName, size: Double(theme.textFont.pointSize)), italicFont: .init(name: theme.italicFont.fontName, size: Double(theme.italicFont.pointSize)), mediumFont: .init(name: theme.mediumFont.fontName, size: Double(theme.mediumFont.pointSize))))
            cachedData = codeSyntaxData[key]
            DispatchQueue.main.async { loadCodeSyntax(key, theme) }
        } else {
            cachedData = .init(highlight: CodeSyntax.cachedSyntax(code: code, language: language, theme: theme).map { ($0.string, $0.spans.map { ($0.range, $0.color.argb) }) })
        }
        var parts: [(range: NSRange, color: NSColor)] = []
        if let highlight = cachedData?.highlight {
            CodeSyntax.apply((highlight.string, highlight.spans.map { ($0.range, NSColor(argb: $0.color)) }), to: text, offset: range.location) { part, color in
                parts.append((part, color))
            }
        }
        return parts
    },
    generateSyntaxThemeParams: generateSyntaxThemeParams(_:bubbled:isIncoming:),
    showShareMessages: { context, message, groupedMessages, analyticsContext in
        let journey = AnalyticsShareJourney(context: analyticsContext, entry: groupedMessages == nil ? .messageAction : .albumAction)
        guard let controller = LoomScreens.modal("share.modal", context: context, native: ["share": ShareMessageObject(context.concrete, message, groupedMessages ?? []), "analyticsContext": analyticsContext as Any, "shareJourney": journey as Any]) else {
            journey.discard()
            return
        }
        controller.analyticsContext = analyticsContext
        LoomScreens.present(controller, for: context.window)
    }, pushReactionPeerInfo: { context, peerId, messageId, analyticsContext in
        PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context.concrete, peerId: peerId, source: .reaction(messageId), analyticsContext: analyticsContext)
    }, pushEditPeerInfo: { context, peerId in
        PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context as! AccountContext, peerId: peerId, initialState: .Edit)
    }, showChannelParticipant: { context, peerId, participant, analyticsContext, source in
        LoomScreens.present("channel.participant", context: context, state: ["peerId": .string(String(peerId.toInt64()))], native: ["participant": participant, "analyticsContext": analyticsContext as Any], source: source)
    },
    participantModerationMenuItems: channelParticipantModerationMenuItems(context:channel:member:participant:),
    showFragmentAdsInfo: { context, message, interactions, source in
        LoomScreens.present("monetization.fragment_ads_info", context: context, native: ["message": message as Any, "interaction": interactions as Any], source: source)
    }, showTranslateModal: { context, from, toLang, text, entities, source, onToneChanged, translateEntireChat, analyticsContext in
        let options: (canBreak: Bool, rich: Bool, page: InstantPage?, entities: [MessageTextEntity])
        switch source {
        case let .richMessage(_, page): options = (true, true, page, entities)
        case .poll: options = (false, false, nil, entities)
        case .message, .selectedText: options = (true, false, nil, entities)
        case .transcription: options = (true, false, nil, [])
        }
        LoomScreens.present("translate.modal", context: context, state: ["from": .string(from ?? ""), "toLang": .string(toLang), "text": .string(text), "fromRevealed": .bool(!options.canBreak), "rich": .bool(options.rich), "dismissOnly": true],
                            native: ["entities": options.entities, "messageId": source.messageId as Any, "richMessagePage": options.page as Any, "onToneChanged": onToneChanged as Any, "translateEntireChat": translateEntireChat as Any, "analyticsContext": analyticsContext])
    },
    makeDownloadSearch: { context in
        context.bindings.mainViewController?.makeDownloadSearch()
    }, makeForwardMessagesObject: { context, messages, album, getMessages, analyticsContext in
        return ForwardMessagesObject(context.concrete, messages: messages, album: album, getMessages: getMessages, analyticsContext: analyticsContext)
    },
    antiSpamBotConfiguration: AntiSpamBotConfiguration.with(appConfiguration:),
    checkForUpdates: {
        (Platform.current.application.delegate as? AppDelegate)?.checkForUpdates("")
    }, navigateToScheduledChat: { context, chatLocation in
        navigateToChat(navigation: context.bindings.rootNavigation(), context: context as! AccountContext, chatLocation: chatLocation, mode: .scheduled)
    }, messageNewReactions: { message, reaction, isTags in
        return message.newReactions(with: reaction, isTags: isTags)
    }, makeReactionsWindow: { context, peerId, selectedItems, picker, react, reactLarge in
        let selected = selectedItems.map { EmojiesSectionRowItem.SelectedItem(source: $0.source, style: $0.type) }
        let window: ReactionsWindowController
        switch picker {
        case let .reactions(tags):
            window = ReactionsWindowController(context as! AccountContext, peerId: peerId, selectedItems: selected, react: react, reactLarge: reactLarge, orderedTags: tags)
        case .messageEffects:
            window = ReactionsWindowController(context as! AccountContext, peerId: peerId, selectedItems: selected, react: react, moveTop: true, mode: .messageEffects)
        }
        return { slot in
            if let source = ChatReactionSlot.source(for: slot) { window.show(source) }
        }
    }, currentCountriesConfiguration: { context in
        return (context as! AccountContext).currentCountriesConfiguration
    }, reactionSettings: { context in
        return (context as! AccountContext).reactionSettings
    }, wallet: makeChatHistoryWalletHooks())
    hooks.executeTrackedMessageLink = { value, report in
        executeTrackedFeedMessageLink(value, progress: LoomSpinnerBinding.current, report: report)
    }
    hooks.linkValues = { text, type, onlyInApp, context, openInfo, hashtag, command, applyProxy, dotInMention in
        detectedLinkValues(in: text, type: type, onlyInApp: onlyInApp, context: context as? AccountContext, openInfo: openInfo, hashtag: hashtag, command: command, applyProxy: applyProxy, dotInMention: dotInMention)
    }
    ChatHistoryUIHooks.install(hooks)
    var moderationHooks = PeerModerationHooks()
    moderationHooks.makeTagPreviewItem = { width, context, peer, tag, rankType, previewMessage, presentation, getGradientOffsetRect in
        let groupPeerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(0))
        let groupPeer = TelegramGroup(id: groupPeerId, title: "", photo: [], participantCount: 0, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)

        let chatInteraction = ChatInteraction(chatLocation: .peer(groupPeerId), context: context, isLogInteraction: true, disableSelectAbility: true)
        chatInteraction.inheritedAnalyticsContext = Analytics.shared.unresolvedContext()
        chatInteraction.isMemberTagPreview = true
        chatInteraction.getGradientOffsetRect = getGradientOffsetRect

        let fromUser = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(peer.id.id._internalGetInt64Value() % 7 * 100)), accessHash: nil, firstName: peer.compactDisplayTitle, lastName: "", username: nil, phone: nil, photo: peer.profileImageRepresentations, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: peer.emojiStatus, usernames: [], storiesHidden: nil, nameColor: peer.nameColor, backgroundEmojiId: peer.backgroundEmojiId, profileColor: peer.profileColor, profileBackgroundEmojiId: peer.profileBackgroundEmojiId, subscriberCount: nil, verificationIconFileId: nil)

        let rank = tag.isEmpty ? nil : tag
        let badgeType: AdminBadgeType = switch rankType {
        case .none: .none
        case .admin: .admin
        case .owner: .owner
        }
        let message = Message(stableId: 0, stableVersion: 0, id: MessageId(peerId: groupPeerId, namespace: 0, id: 0), globallyUniqueId: 0, groupingKey: 0, groupInfo: nil, threadId: nil, timestamp: 60 * 22 + 60 * 60 * 18, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: fromUser, text: previewMessage, attributes: [], media: [], peers: SimpleDictionary([fromUser.id: fromUser, groupPeerId: groupPeer]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])

        let entry: ChatHistoryEntry = .MessageEntry(message, MessageIndex(message), true, presentation.bubbled ? .bubble : .list, .Full(rank: rank, rankType: rank != nil ? badgeType : .none, header: .normal), nil, ChatHistoryEntryData(nil, MessageEntryAdditionalData(), AutoplayMediaPreferences.defaultSettings))

        return ChatMessagePreview.makeRow(CGSize(width: width + 40, height: 0), entry: entry, interaction: chatInteraction, presentation: presentation)
    }
    moderationHooks.selectAddMembers = { context, title in
        LoomPeerPicker.present(window: context.window, context: context, title: title, source: .contacts(settings: [.contacts, .remote, .excludeBots]))
    }
    moderationHooks.selectSearchChannelMember = { context, peerId, manager, title, makeContextMenuItems in
        let participants = Atomic<[PeerId: RenderedChannelParticipant]>(value: [:])
        let source: PeerPickerSource = .channelMembers(peerId: peerId, manager: manager, settings: [], participants: participants, contextMenu: { peer, closeSearch in
            makeContextMenuItems(peer, closeSearch, participants.with { $0[peer.id] })
        })
        return LoomPeerPicker.present(window: context.window, context: context, title: title, source: source, limit: 1) |> deliverOnMainQueue |> map { $0.first }
    }
    PeerModerationHooks.install(moderationHooks)
}

@available(macOS 10.15, *)
extension WalletChatCardView: @retroactive ChatWalletCardView {
    public var slot: LoomViewSlot { LoomViewSlot(view) }
    public func acceptTransferDiamond(_ slot: LoomViewSlot) {
        if let diamond = slot.owner as? InteractiveDiamondView { acceptTransferDiamond(diamond) }
    }
}
