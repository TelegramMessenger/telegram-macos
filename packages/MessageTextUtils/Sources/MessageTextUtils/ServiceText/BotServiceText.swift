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
    func botText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        var entities: [MessageTextEntity] = []
        switch action {
        case .phoneNumberRequest:
            text = L.chatService.phoneNumberRequest
        case let .gameScore(gameId: _, score: score):
            var gameName:String = ""
            for attr in message.attributes {
                if let attr = attr as? ReplyMessageAttribute {
                    if let message = message.associatedMessages[attr.messageId], let gameMedia = message.anyMedia as? TelegramMediaGame {
                        gameName = gameMedia.name
                    }
                }
            }
            text = L.chatList.serviceGameScored1(Int(score), gameName)
            if let peer = coreMessageMainPeer(message) {
                if peer.isGroup || peer.isSupergroup {
                    text = (message.author?.compactDisplayTitle ?? "") + " " + text
                }
            }
        case let .botDomainAccessGranted(domain):
            text = L.chat.serviceBotPermissionAllowed(domain)
        case  let .botAppAccessGranted(appName, _):
            text = L.authSessions.messageApp(appName ?? "")
        case let .botSentSecureValues(types):
            let permissions = types.map({$0.rawValue}).joined(separator: ", ")
            text = L.chat.serviceSecureIdAccessGranted(peer.displayTitle, permissions)
        case let .webViewData(data):
            text = L.chat.serviceWebData(data)
        case .attachMenuBotAllowed:
            text = L.chat.serviceBotWriteAllowed
        case let .requestedPeer(_, peerIds):
            if let botPeer = message.peers[message.id.peerId] {
                if peerIds.count == 1, let peer = message.peers[peerIds[0]] {
                    text = L.chat.servicePeerRequested(peer.displayTitle, botPeer.displayTitle)
                } else {
                    let string: String = peerIds.compactMap { message.peers[$0]?.displayTitle }.joined(separator: ", ")
                    text = L.chat.servicePeerRequestedMultiple(string, botPeer.displayTitle)
                }
            }
        case let .botInvite(inviterId):
            let invitation = botInvitationServiceText(message: message, inviterId: inviterId)
            text = invitation.text
            if let range = invitation.inviterRange {
                entities.append(.init(range: range.location ..< NSMaxRange(range), type: .TextMention(peerId: inviterId)))
            }
        case let .managedBotCreated(botId):
            let botName = message.peers[botId]?.displayTitle ?? ""
            text = L.textUtils.managedBotCreated(authorName, botName)
        default:
            break
        }
        return (text, entities)
    }
}
