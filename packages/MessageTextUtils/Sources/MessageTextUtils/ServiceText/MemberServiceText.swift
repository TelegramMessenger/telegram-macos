import Cocoa
import TelegramCore
import TGCurrencyFormatter
import Postbox
import LoomNative
import SwiftSignalKit
import CurrencyFormat
import ColorPalette
import InputView
import Localization
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import MessageUtils
import TelegramContext
import SecureIdUtils
import InlineStickerLayer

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
            if authorId == accountPeerId {
                text = L.textUtils.joinedViaCommunityYou
            } else {
                text = L.textUtils.joinedViaCommunity(authorName)
            }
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
            if authorId == accountPeerId {
                if message.peers[message.id.peerId]?.isChannel == true {
                    text = L.chatService.joinedChannelByRequest
                } else {
                    text = L.chatService.joinedGroupByRequest
                }
            } else {
                if message.peers[message.id.peerId]?.isChannel == true {
                    text = L.chatService.userJoinedChannelByRequest(authorName)
                } else {
                    text = L.chatService.userJoinedGroupByRequest(authorName)
                }
            }
        case .joinedChannel:
            text = L.chatService.joinedChannel
        case let .groupCreatorChange(groupCreatorChange):
            var targetName = ""
            if let peer = message.peers[groupCreatorChange.targetPeerId] {
                targetName = peer.displayTitle
            }
            switch groupCreatorChange.kind {
            case .pending:
                text = L.notification.groupCreatorChangePending(authorName, targetName)
            case .applied:
                text = L.notification.groupCreatorChangeApplied(authorName, targetName)
            }
        default:
            break
        }
        return (text, [])
    }
}
