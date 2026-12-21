import TelegramCore
import TelegramTheme
import TelegramUtils

extension ServiceTextContext {
    func memberText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        switch action {
        case let .communityChanged(communityId):
            var communityName = ""
            if let communityId = communityId, let community = message.peers[communityId] as? TelegramCommunity {
                communityName = community.title
            }
            if !communityName.isEmpty {
                text = L.textUtils.addedToCommunity(communityName)
            } else {
                text = L.textUtils.removedFromCommunity
            }
        case .joinedViaCommunity:
            text = joinedViaCommunityServiceText(authorName: authorName, authoredByAccount: authorId == accountPeerId)
        case let .addedMembers(peerIds: peerIds):
            if peerIds.first == authorId {
                text = L.chat.serviceGroupAddedSelf(authorName)
            } else {
                text = L.chat.serviceGroupAddedMembers1(authorName, peerDebugDisplayTitles(peerIds, message.peers))
            }
        case let .joinedByLink(inviter: peerId):
            if peerId == authorId {
                text = L.chat.serviceGroupJoinedByLink(L.chat.serviceYou)
            } else {
                text = L.chat.serviceGroupJoinedByLink(authorName)
            }
        case let .removedMembers(peerIds: peerIds):
            if peerIds.first == authorId {
                text = L.chat.serviceGroupRemovedSelf(authorName)
            } else {
                text = L.chat.serviceGroupRemovedMembers1(authorName, peerCompactDisplayTitles(peerIds, message.peers))
            }
        case .peerJoined:
            text = L.chat.servicePeerJoinedTelegram(authorName)
        case .joinedByRequest:
            let isChannel = message.peers[message.id.peerId]?.isChannel == true
            text = joinedByRequestServiceText(authorName: authorName, authoredByAccount: authorId == accountPeerId, isChannel: isChannel)
        case .joinedChannel:
            text = L.chatService.joinedChannel
        case let .groupCreatorChange(groupCreatorChange):
            let targetName = message.peers[groupCreatorChange.targetPeerId]?.displayTitle ?? ""
            text = groupCreatorChangeServiceText(groupCreatorChange, authorName: authorName, targetName: targetName)
        default:
            break
        }
        return (text, [])
    }
}


func joinedByRequestServiceText(authorName: String, authoredByAccount: Bool, isChannel: Bool) -> String {
    switch (authoredByAccount, isChannel) {
    case (true, true): return L.chatService.joinedChannelByRequest
    case (true, false): return L.chatService.joinedGroupByRequest
    case (false, true): return L.chatService.userJoinedChannelByRequest(authorName)
    case (false, false): return L.chatService.userJoinedGroupByRequest(authorName)
    }
}

func joinedViaCommunityServiceText(authorName: String, authoredByAccount: Bool) -> String {
    return authoredByAccount ? L.textUtils.joinedViaCommunityYou : L.textUtils.joinedViaCommunity(authorName)
}

func groupCreatorChangeServiceText(_ change: TelegramMediaActionType.GroupCreatorChange, authorName: String, targetName: String) -> String {
    switch change.kind {
    case .pending: return L.notification.groupCreatorChangePending(authorName, targetName)
    case .applied: return L.notification.groupCreatorChangeApplied(authorName, targetName)
    }
}
