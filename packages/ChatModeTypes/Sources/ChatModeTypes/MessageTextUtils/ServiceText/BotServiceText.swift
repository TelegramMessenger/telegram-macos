import Foundation
import TelegramCore
import TelegramTheme
import TelegramUtils

extension ServiceTextContext {
    func botText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        var entities: [MessageTextEntity] = []
        switch action {
        case .phoneNumberRequest:
            text = L.chatService.phoneNumberRequest
        case let .gameScore(_, score):
            text = gameScoreServiceText(EngineMessage(message), score: score)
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
            text = secureValuesServiceText(types, peerName: peer.displayTitle)
        case let .webViewData(data):
            text = L.chat.serviceWebData(data)
        case .attachMenuBotAllowed:
            text = L.chat.serviceBotWriteAllowed
        case let .requestedPeer(_, peerIds):
            text = requestedPeerServiceText(EngineMessage(message), peerIds: peerIds)
        case let .botInvite(inviterId):
            let invitation = botInvitationServiceText(message: EngineMessage(message), inviterId: inviterId)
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

func gameScoreServiceText(_ message: EngineMessage, score: Int32) -> String {
    for case let reply as ReplyMessageAttribute in message.attributes.reversed() {
        if let game = message.associatedMessages[reply.messageId]?.anyMedia as? TelegramMediaGame {
            return L.chatList.serviceGameScored1(Int(score), game.name)
        }
    }
    return L.chatList.serviceGameScored1(Int(score), "")
}

func secureValuesServiceText(_ types: [SentSecureValueType], peerName: String) -> String {
    return L.chat.serviceSecureIdAccessGranted(peerName, types.map(\.rawValue).joined(separator: ", "))
}

func requestedPeerServiceText(_ message: EngineMessage, peerIds: [EnginePeer.Id]) -> String {
    guard let bot = message.peers[message.id.peerId] else { return "" }
    if peerIds.count == 1, let peerId = peerIds.first {
        return message.peers[peerId].map { L.chat.servicePeerRequested($0.displayTitle, bot.displayTitle) } ?? ""
    }
    let names = peerIds.compactMap { message.peers[$0]?.displayTitle }.joined(separator: ", ")
    return L.chat.servicePeerRequestedMultiple(names, bot.displayTitle)
}

public extension SentSecureValueType {
    var rawValue: String {
        switch self {
        case .email:
            return L.secureId.requestPermissionEmail
        case .phone:
            return L.secureId.requestPermissionPhone
        case .passport:
            return L.secureId.requestPermissionPassport
        case .address:
            return L.secureId.requestPermissionResidentialAddress
        case .personalDetails:
            return L.secureId.requestPermissionPersonalDetails
        case .driversLicense:
            return L.secureId.requestPermissionDriversLicense
        case .utilityBill:
            return L.secureId.requestPermissionUtilityBill
        case .rentalAgreement:
            return L.secureId.requestPermissionTenancyAgreement
        case .idCard:
            return L.secureId.requestPermissionIDCard
        case .bankStatement:
            return L.secureId.requestPermissionBankStatement
        case .internalPassport:
            return L.secureId.requestPermissionInternalPassport
        case .passportRegistration:
            return L.secureId.requestPermissionPassportRegistration
        case .temporaryRegistration:
            return L.secureId.requestPermissionTemporaryRegistration
        }
    }
}
