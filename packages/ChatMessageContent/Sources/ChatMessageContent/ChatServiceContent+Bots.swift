import Foundation
import TelegramCore
import LoomCore
import Strings
import TelegramTheme
import TelegramUtils
import ChatModeTypes

extension ChatServiceContent {
    mutating func botText(_ action: TelegramMediaActionType) {
        let font = LoomFont.normal(theme.fontSize)
        switch action {
        case let .botDomainAccessGranted(domain):
            appendBotNotice("domain", value: domain)
        case let .botAppAccessGranted(appName, _):
            appendBotNotice("app", value: appName)
        case .phoneNumberRequest:
            composer.append(string: L.chatService.phoneNumberRequest, color: grayTextColor, font: font)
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
            if let text = ChatServicePresentation.text("gameScore", ["score": .int(Int(score)), "game": game.map { .string($0.name) } ?? .null]) {
                composer.append(string: text, color: grayTextColor, font: font)
            }
        case let .botSentSecureValues(types):
            let codes: [Value] = types.map { .int(Int($0.rawValue as Int32)) }
            if let text = ChatServicePresentation.text("secureValues", ["types": .list(codes), "peer": .string(peer.displayTitle)]) {
                composer.append(string: text, color: grayTextColor, font: font)
            }
        case let .webViewData(text):
            appendBotNotice("webData", value: text)
        case .attachMenuBotAllowed:
            appendBotNotice("writeAccess")
        case let .requestedPeer(_, peerIds):
            let names: [Value] = peerIds.map { message.peers[$0].map { .string($0.displayTitle) } ?? .null }
            let bot = message.peers[message.id.peerId].map { Value.string($0.displayTitle) } ?? .null
            if let text = ChatServicePresentation.text("requestedPeer", ["bot": bot, "names": .list(names)]) {
                composer.append(string: text, color: grayTextColor, font: font)
                for peerId in peerIds {
                    guard let peer = message.peers[peerId] else { continue }
                    linkPeer(peerId, range: composer.string.nsstring.range(of: peer.displayTitle), openChat: true)
                }
            }
        case let .botInvite(inviterId):
            let inviter = message.peers[inviterId]?.compactDisplayTitle
            let plan = ChatServicePresentation.record("botInvitation", [
                "inviter": inviter.map(Value.string) ?? .null,
                "forBot": .bool((message.peers[message.id.peerId] as? TelegramUser)?.botInfo != nil)
            ])
            if let text = plan?["text"]?.asString {
                composer.append(string: text, color: grayTextColor, font: font)
                if let length = plan?["linkLength"]?.asInt {
                    linkPeer(inviterId, range: NSRange(location: 0, length: length))
                }
            }
        case let .managedBotCreated(botId):
            let botName = message.peers[botId]?.displayTitle ?? ""
            if let text = ChatServicePresentation.text("managedBot", ["author": .string(authorName), "bot": .string(botName)]) {
                appendLinkingAuthor(text, color: grayTextColor, font: font)
                linkPeer(botId, range: composer.string.nsstring.range(of: botName))
            }
        default:
            break
        }
    }

    private func appendBotNotice(_ kind: String, value: String? = nil) {
        if let text = ChatServicePresentation.text("botNotice", ["kind": .string(kind), "value": value.map(Value.string) ?? .null]) {
            composer.append(string: text, color: grayTextColor, font: .normal(theme.fontSize))
        }
    }
}
