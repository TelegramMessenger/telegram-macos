import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import Localization
import MessageUtils
import TelegramContext
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func memberText(_ action: TelegramMediaActionType) {
        let message = self.message
        let chatInteraction = self.chatInteraction
        let context = self.context
        let entry = self.entry
        let theme = self.theme
        let grayTextColor = self.grayTextColor
        let authorId = self.authorId
        let authorName = self.authorName
        let nameColor = self.nameColor
        let attributedString = self.attributedString
        switch action {
        case let .addedMembers(peerIds):
            if peerIds.first == authorId {
                let _ =  attributedString.append(string: L.chat.serviceGroupAddedSelf(authorName), color: grayTextColor, font: NSFont.normal(theme.fontSize))
            } else {
                let _ =  attributedString.append(string: L.chat.serviceGroupAddedMembers1(authorName, ""), color: grayTextColor, font: NSFont.normal(theme.fontSize))
                for peerId in peerIds {
                    
                    if let peer = message.peers[peerId] {
                        let range = attributedString.append(string: peer.displayTitle, color: nameColor(peer.id), font: .medium(theme.fontSize))
                        if range.location != NSNotFound {
                            let link = ChatHistoryLink.peerInfo(link: "", peerId: peerId, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                            attributedString.add(link: link, for: range, color: nameColor(peerId))
                            if peerId != peerIds.last {
                                _ = attributedString.append(string: ", ", color: grayTextColor, font: .normal(theme.fontSize))
                            }
                            if range.location != NSNotFound {
                                //attributedString.insert(.embeddedAvatar(.init(peer), space: !noSpace, link: link), at: range.location)
                                if peerId == peerIds.last {
                                    attributedString.insert(.initialize(string: " "), at: range.location)
                                }
                            }
                        }
                    }
                }
            }
            linkAuthorName()
        case let .removedMembers(peerIds):
            if peerIds.first == message.author?.id {
                let _ =  attributedString.append(string: L.chat.serviceGroupRemovedSelf(authorName), color: grayTextColor, font: .normal(theme.fontSize))
            } else {
                let _ =  attributedString.append(string: L.chat.serviceGroupRemovedMembers1(authorName, ""), color: grayTextColor, font: .normal(theme.fontSize))
                for peerId in peerIds {
                    
                    if let peer = message.peers[peerId] {
                        let range = attributedString.append(string: peer.displayTitle, color: nameColor(peerId), font: .medium(theme.fontSize))
                        if range.location != NSNotFound {
                            let link = ChatHistoryLink.peerInfo(link: "", peerId: peerId, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                            attributedString.add(link: link, for: range, color: nameColor(peer.id))
                            if peerId != peerIds.last {
                                _ = attributedString.append(string: ", ", color: grayTextColor, font: .normal(theme.fontSize))
                            }
                            if range.location != NSNotFound {
                       //         attributedString.insert(.embeddedAvatar(.init(peer), space: !noSpace, link: link), at: range.location)
                                if peerId == peerIds.last {
                                    attributedString.insert(.initialize(string: " "), at: range.location)
                                }
                            }
                        }
                    }
                }
            }
            linkAuthorName()
        case .joinedByLink:
            appendLinkingAuthor(L.chat.serviceGroupJoinedByLink(authorName), color: grayTextColor, font: .normal(theme.fontSize))
        case .peerJoined:
            appendLinkingAuthor(L.chat.servicePeerJoinedTelegram(authorName), color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case .joinedByRequest:
            let text: String
            if authorId == context.peerId {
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
            appendLinkingAuthor(text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case .joinedChannel:
            let text = L.chatService.joinedChannel
            let _ = attributedString.append(string: text, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            if let recommendedChannels = entry.additionalData.recommendedChannels, !recommendedChannels.channels.isEmpty, !recommendedChannels.isHidden {
                self.suggestChannelsData = .init(channels: recommendedChannels, context: context, presentation: theme)
            }
        case let .communityChanged(communityId):
            if let communityId = communityId, let community = message.peers[communityId] as? TelegramCommunity {
                let addedPeer = message.peers[message.id.peerId]
                let text: String
                if let user = addedPeer as? TelegramUser, user.botInfo != nil {
                    text = L.chatService.botAddedToCommunity(community.title)
                } else if let channel = addedPeer as? TelegramChannel, case .broadcast = channel.info {
                    text = L.chatService.channelAddedToCommunity(community.title)
                } else if authorId == context.peerId {
                    text = L.chatService.youAddedGroup(community.title)
                } else {
                    text = L.chatService.addedGroup(authorName, community.title)
                }
                self.communityChangedData = .init(text: .init(.initialize(string: text, color: grayTextColor, font: .normal(.text)), alignment: .center), communityId: communityId)
            } else if communityId == nil {
                let _ = attributedString.append(string: L.textUtils.removedFromCommunity, color: grayTextColor, font: NSFont.normal(theme.fontSize))
            }
        case .joinedViaCommunity:
            let text: String
            if authorId == context.peerId {
                text = L.textUtils.joinedViaCommunityYou
            } else {
                text = L.textUtils.joinedViaCommunity(authorName)
            }
            let _ = attributedString.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
            if let authorId = authorId, authorId != context.peerId {
                let range = attributedString.string.nsstring.range(of: authorName)
                if range.location != NSNotFound {
                    let link = ChatHistoryLink.peerInfo(link: "", peerId: authorId, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                    attributedString.add(link: link, for: range, color: grayTextColor)
                    attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: range)
                }
            }
        case let .groupCreatorChange(groupCreatorChange):
            var targetName = ""
            if let peer = message.peers[groupCreatorChange.targetPeerId] {
                targetName = peer.displayTitle
            }
            let text: String
            switch groupCreatorChange.kind {
            case .pending:
                text = L.notification.groupCreatorChangePending(authorName, targetName)
            case .applied:
                text = L.notification.groupCreatorChangeApplied(authorName, targetName)
            }
            appendLinkingAuthor(text, color: grayTextColor, font: .normal(.text))
            let range = attributedString.string.nsstring.range(of: targetName)
            if range.location != NSNotFound {
                let link = ChatHistoryLink.peerInfo(link: "", peerId: groupCreatorChange.targetPeerId, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                attributedString.add(link: link, for: range, color: nameColor(groupCreatorChange.targetPeerId))
                attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: range)
            }
        default:
            break
        }
    }
}
