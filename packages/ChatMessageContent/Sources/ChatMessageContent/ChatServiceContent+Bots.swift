import Foundation
import TelegramCore
import LoomApp
import Strings
import TelegramTheme
import TelegramUtils
import ChatModeTypes

extension ChatServiceContent {
    mutating func botText(_ action: TelegramMediaActionType) {
        switch action {
        case let .botDomainAccessGranted(domain):
            appendBotNotice("domain", value: domain)
        case let .botAppAccessGranted(appName, _):
            appendBotNotice("app", value: appName)
        case let .gameScore(_, score):
            let message = self.message
            let game = message.attributes.reversed().lazy.compactMap { attribute -> TelegramMediaGame? in
                guard let reply = attribute as? ReplyMessageAttribute else { return nil }
                return message.associatedMessages[reply.messageId]?.anyMedia as? TelegramMediaGame
            }.first
            if let authorId {
                let range = composer.append(string: authorName, color: linkColor, font: .medium(theme.fontSize))
                if range.location != NSNotFound {
                    linkPeer(authorId, range: range)
                    composer.append(string: " ")
                }
            }
            append(ChatServicePresentation.resolve("gameScore", ["score": .int(Int(score)), "game": game.map { .string($0.name) } ?? .null]))
        case let .botSentSecureValues(types):
            let codes: [Value] = types.map { .int(Int($0.rawValue as Int32)) }
            append(ChatServicePresentation.resolve("secureValues", ["types": .list(codes), "peer": .string(peer.displayTitle)]))
        case let .webViewData(text):
            appendBotNotice("webData", value: text)
        case .attachMenuBotAllowed:
            appendBotNotice("writeAccess")
        case let .requestedPeer(_, peerIds):
            let names: [Value] = peerIds.map { message.peers[$0].map { .string($0.displayTitle) } ?? .null }
            let bot = message.peers[message.id.peerId].map { Value.string($0.displayTitle) } ?? .null
            append(ChatServicePresentation.resolve("requestedPeer", ["bot": bot, "names": .list(names)]), people: peerIds.filter { message.peers[$0] != nil }, openChat: true)
        case let .botInvite(inviterId):
            let inviter = message.peers[inviterId]?.compactDisplayTitle
            append(ChatServicePresentation.resolve("botInvitation", [
                "inviter": inviter.map(Value.string) ?? .null,
                "forBot": .bool((message.peers[message.id.peerId] as? TelegramUser)?.botInfo != nil)
            ]), people: [inviterId])
        case let .managedBotCreated(botId):
            let botName = message.peers[botId]?.displayTitle ?? ""
            append(ChatServicePresentation.resolve("managedBot", ["author": .string(authorName), "bot": .string(botName)]), people: [botId])
        default:
            break
        }
    }

    private func appendBotNotice(_ kind: String, value: String? = nil) {
        append(ChatServicePresentation.resolve("botNotice", ["kind": .string(kind), "value": value.map(Value.string) ?? .null]))
    }
}
