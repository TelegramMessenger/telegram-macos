import LoomApp
import TelegramCore
import TelegramMediaImages
import TelegramUtils

extension ServiceTextContext {
    func botText(_ action: TelegramMediaActionType) -> (String, [MessageTextEntity]) {
        var text: String = ""
        var entities: [MessageTextEntity] = []
        switch action {
        case .phoneNumberRequest:
            text = L.chatService.phoneNumberRequest
        case let .gameScore(_, score):
            var gameName = ""
            for case let reply as ReplyMessageAttribute in message.attributes.reversed() {
                if let game = message.associatedMessages[reply.messageId]?.anyMedia as? TelegramMediaGame {
                    gameName = game.name
                    break
                }
            }
            text = L.chatList.serviceGameScored1(Int(score), gameName)
            if peer.isGroup || peer.isSupergroup {
                text = (message.author?.compactDisplayTitle ?? "") + " " + text
            }
        case let .botDomainAccessGranted(domain):
            text = L.chat.serviceBotPermissionAllowed(domain)
        case  let .botAppAccessGranted(appName, _):
            text = L.authSessions.messageApp(appName ?? "")
        case let .botSentSecureValues(types):
            text = ChatServicePresentation.text("secureValues", [
                "types": .list(types.map { .int(Int($0.rawValue)) }),
                "peer": .string(peer.displayTitle),
                "plain": true
            ]) ?? ""
        case let .webViewData(data):
            text = L.chat.serviceWebData(data)
        case .attachMenuBotAllowed:
            text = L.chat.serviceBotWriteAllowed
        case let .requestedPeer(_, peerIds):
            let names: [Value] = peerIds.map { message.peers[$0].map { .string($0.displayTitle) } ?? .null }
            let bot = message.peers[message.id.peerId].map { Value.string($0.displayTitle) } ?? .null
            text = ChatServicePresentation.text("requestedPeer", ["bot": bot, "names": .list(names), "plain": true]) ?? ""
        case let .botInvite(inviterId):
            let inviter = message.peers[inviterId]?.compactDisplayTitle ?? ""
            text = ChatServicePresentation.text("botInvitation", [
                "inviter": .string(inviter),
                "forBot": .bool((message.peers[message.id.peerId] as? TelegramUser)?.botInfo != nil),
                "plain": true
            ]) ?? ""
            if !inviter.isEmpty {
                entities.append(.init(range: 0 ..< inviter.utf16.count, type: .TextMention(peerId: inviterId)))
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
