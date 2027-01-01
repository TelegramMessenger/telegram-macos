import TelegramCore
import CurrencyFormat
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils

func incomingGramTransferPreviewText(_ message: EngineRawMessage, accountPeerId: EnginePeer.Id, includeDiamond: Bool) -> String? {
    guard message.effectivelyIncoming(accountPeerId) else {
        return nil
    }
    for media in message.media {
        guard let action = media as? TelegramMediaAction, case let .gramTransfer(amount, _, _, _, _, onrampProviderName) = action.action else {
            continue
        }
        let amountText = (includeDiamond ? "💎" : "") + formatGramsText(amount, maxDecimalPositions: 3)
        if message.id.peerId == servicePeerId {
            if let onrampProviderName, !onrampProviderName.isEmpty {
                return L.chat.serviceGramTransferReceived(amountText)
            }
            return L.chat.serviceGramTransferUnknown(amountText)
        }
        return L.chat.serviceGramTransferIncoming(amountText)
    }
    return nil
}

struct ServiceTextContext {
    let message: EngineRawMessage
    let peer: EngineRawPeer
    let accountPeerId: EnginePeer.Id
    let authorId: EnginePeer.Id?
    let authorName: String
    let isReplied: Bool
    var context: (any AccountContextProtocol)?

    func text(for action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        switch action {
        case .joinedViaCommunity, .addedMembers, .removedMembers, .joinedByLink, .joinedByRequest, .joinedChannel, .peerJoined, .groupCreatorChange, .groupCreated:
            let sentence = ChatServicePresentation.members(action, in: message, by: authorName, byAccount: authorId == accountPeerId, plain: true) { ids in
                let people = ids.compactMap { message.peers[$0] }
                if case .removedMembers = action { return people.map(\.compactDisplayTitle) }
                return people.map(\.displayTitle)
            }
            return (ChatServicePresentation.plain(sentence) ?? "", [])
        case let .communityChanged(communityId):
            guard let communityId else { return (L.textUtils.removedFromCommunity, []) }
            return ((message.peers[communityId] as? TelegramCommunity).map { L.textUtils.addedToCommunity($0.title) } ?? "", [])
        case .channelMigratedFromGroup, .groupMigratedToChannel, .historyCleared, .historyScreenshot, .messageAutoremoveTimeoutUpdated, .photoUpdated, .pinnedMessageUpdated, .titleUpdated, .setChatTheme, .setChatWallpaper, .setSameChatWallpaper, .suggestedProfilePhoto, .suggestedBirthday, .copyProtectionToggle, .copyProtectionRequest, .geoProximityReached, .customText, .unknown:
            return chatText(action)
        case .botDomainAccessGranted, .botAppAccessGranted, .botSentSecureValues, .attachMenuBotAllowed, .requestedPeer, .webViewData, .phoneNumberRequest, .gameScore, .botInvite, .managedBotCreated:
            return botText(action)
        case .phoneCall, .groupPhoneCall, .inviteToGroupPhoneCall, .conferenceCall:
            return callText(action)
        case .topicCreated, .topicEdited:
            return forumTopicServiceText(action, authorName: authorName, authoredByAccount: authorId == accountPeerId)
        case .todoCompletions, .todoAppendTasks, .pollOptionAppended, .pollOptionDeleted:
            return todoText(action)
        case .paymentSent, .paymentRefunded, .giftPremium, .giftCode, .giveawayLaunched, .giveawayResults, .boostsApplied, .giftStars, .prizeStars, .paidMessagesRefunded, .paidMessagesPriceEdited, .giftTon, .gramTransfer, .walletTonConnectRequest, .suggestedPostApprovalStatus, .suggestedPostSuccess, .suggestedPostRefund, .noPaidMessagesTokenUsed:
            return paymentText(action)
        case .starGift, .starGiftUnique, .starGiftPurchaseOffer, .starGiftPurchaseOfferDeclined, .starGiftOnchainOffer:
            return giftText(action)
        }
    }
}

public func serviceMessageText(_ message: EngineRawMessage, context: any AccountContextProtocol) -> (String, [MessageTextEntity], [EngineMedia.Id : EngineRawMedia]) {
    serviceMessageText(message, accountPeerId: context.account.peerId, context: context)
}

func serviceMessageText(_ message: EngineRawMessage, accountPeerId: EnginePeer.Id, context: (any AccountContextProtocol)? = nil, isReplied: Bool = false) -> (String, [MessageTextEntity], [EngineMedia.Id : EngineRawMedia]) {
    if let text = message.vanishingMediaText { return (text, [], [:]) }
    guard let action = message.extendedMedia as? TelegramMediaAction, let peer = coreMessageMainPeer(message) else {
        return ("", [], [:])
    }
    var authorName: String = ""
    if let displayTitle = message.author?.displayTitle {
        if message.author?.id == accountPeerId {
            authorName = L.chat.serviceYou
        } else {
            authorName = displayTitle
        }
    }
    let context = ServiceTextContext(message: message, peer: peer, accountPeerId: accountPeerId, authorId: message.author?.id, authorName: authorName, isReplied: isReplied, context: context)
    let (text, entities) = LocalizedArguments.withoutMarks { context.text(for: action.action) }
    return (text, entities, [:])
}
