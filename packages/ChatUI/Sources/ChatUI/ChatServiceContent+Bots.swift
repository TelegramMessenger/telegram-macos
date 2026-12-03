import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import Localization
import MessageTextUtils
import MessageUtils
import SecureIdUtils
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func botText(_ action: TelegramMediaActionType) {
        let message = self.message
        let peer = self.peer
        let chatInteraction = self.chatInteraction
        let theme = self.theme
        let linkColor = self.linkColor
        let grayTextColor = self.grayTextColor
        let authorId = self.authorId
        let authorName = self.authorName
        let nameColor = self.nameColor
        let attributedString = self.attributedString
        switch action {
        case let .botDomainAccessGranted(domain):
            let _ = attributedString.append(string: L.chat.serviceBotPermissionAllowed(domain), color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .botAppAccessGranted(appName, _):
            let _ = attributedString.append(string: L.authSessions.messageApp(appName ?? ""), color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .gameScore(gameId: _, score: score):
            
            var gameName:String = ""
            for attr in message.attributes {
                if let attr = attr as? ReplyMessageAttribute {
                    if let message = message.associatedMessages[attr.messageId], let gameMedia = message.anyMedia as? TelegramMediaGame {
                        gameName = gameMedia.name
                    }
                }
            }
            
            if let authorId = authorId {
                let range = attributedString.append(string: authorName, color: linkColor, font: NSFont.medium(theme.fontSize))
                if range.location != NSNotFound {
                    let link = ChatHistoryLink.peerInfo(link: "", peerId:authorId, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                    attributedString.add(link: link, for: range, color: nameColor(authorId))
                    _ = attributedString.append(string: " ")
                    
                }
            }
            _ = attributedString.append(string: L.chatList.serviceGameScored1(Int(score), gameName), color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .botSentSecureValues(types):
            let permissions = types.map({$0.rawValue}).joined(separator: ", ")
             _ = attributedString.append(string: L.chat.serviceSecureIdAccessGranted(peer.displayTitle, permissions), color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .webViewData(text):
            let _ =  attributedString.append(string: L.chat.serviceWebData(text), color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case .attachMenuBotAllowed:
            _ = attributedString.append(string: L.chat.serviceBotWriteAllowed, color: grayTextColor, font: NSFont.normal(theme.fontSize))
        case let .requestedPeer(_, peerIds):
            
            if let botPeer = message.peers[message.id.peerId] {
                _ = botPeer.displayTitle
                let resultTitleString: String
                if peerIds.count == 1 {
                    if let peer = message.peers[peerIds[0]] {
                        resultTitleString = L.chat.servicePeerRequested(peer.displayTitle, botPeer.displayTitle)
                    } else {
                        resultTitleString = ""
                    }
                } else {
                    let peers: [String] = peerIds.compactMap { message.peers[$0]?.displayTitle }
                    resultTitleString = L.chat.servicePeerRequestedMultiple(peers.joined(separator: ", "), botPeer.displayTitle)
                }

                _ = attributedString.append(string: resultTitleString, color: grayTextColor, font: NSFont.normal(theme.fontSize))
                
                for peerId in peerIds {
                    if let peer = message.peers[peerId] {
                        let range = attributedString.string.nsstring.range(of: peer.displayTitle)
                        if range.location != NSNotFound {
                            let link = ChatHistoryLink.peerInfo(link: "", peerId: peerId, action:nil, openChat: true, postId: nil, callback: chatInteraction.openInfo)
                            attributedString.add(link: link, for: range, color: nameColor(peerId))
                            attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: range)
                           // attributedString.insert(.embeddedAvatar(.init(peer), space: !noSpace, link: link), at: range.location)
                        }
                    }

                }
                

            }
        case let .botInvite(inviterId):
            let invitation = botInvitationServiceText(message: message, inviterId: inviterId)
            _ = attributedString.append(string: invitation.text, color: grayTextColor, font: .normal(theme.fontSize))
            if let range = invitation.inviterRange {
                let link = ChatHistoryLink.peerInfo(link: "", peerId: inviterId, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                attributedString.add(link: link, for: range, color: nameColor(inviterId))
                attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: range)
            }
        case let .managedBotCreated(botId):
            let botName = message.peers[botId]?.displayTitle ?? ""
            appendLinkingAuthor(L.chatService.managedBotCreated(authorName, botName), color: grayTextColor, font: .normal(theme.fontSize))
            let botRange = attributedString.string.nsstring.range(of: botName)
            if botRange.location != NSNotFound {
                let link = ChatHistoryLink.peerInfo(link: "", peerId: botId, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
                attributedString.add(link: link, for: botRange, color: nameColor(botId))
                attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: botRange)
            }
        default:
            break
        }
    }
}
