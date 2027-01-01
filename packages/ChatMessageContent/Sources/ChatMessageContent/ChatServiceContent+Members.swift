import Foundation
import ChatCore
import ChatModeTypes
import TelegramCore
import LoomApp
import Strings
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func memberText(_ action: TelegramMediaActionType) {
        let byAccount = authorId == context.peerId
        switch action {
        case let .communityChanged(communityId):
            let community = communityId.flatMap { message.peers[$0] as? TelegramCommunity }
            let added = message.peers[message.id.peerId]
            let channel: Bool
            if let added = added as? TelegramChannel, case .broadcast = added.info { channel = true } else { channel = false }
            let plan = ChatServicePresentation.record("communityChanged", [
                "title": community.map { .string($0.title) } ?? .null, "linked": .bool(communityId != nil),
                "author": .string(authorName), "byAccount": .bool(byAccount), "bot": .bool((added as? TelegramUser)?.botInfo != nil), "channel": .bool(channel)
            ])
            guard let text = plan?["text"] else { return }
            if plan?["asset"]?.isTruthy == true, let communityId {
                communityChangedData = .init(text: ChatServicePresentation.plain(text) ?? "", communityId: communityId)
            } else {
                append(text)
            }
        default:
            var people: [EnginePeer.Id] = []
            let sentence = ChatServicePresentation.members(action, in: message, by: authorName, byAccount: byAccount) { ids in
                people = ids.filter { message.peers[$0] != nil }
                return people.compactMap { message.peers[$0]?.displayTitle }
            }
            var size: CGFloat?
            if case .groupCreatorChange = action { size = .text }
            append(sentence, size: size, people: people)
        }
    }

    func serviceMemberLinks(_ entries: [Value], peerIds: [EnginePeer.Id]) -> ChatTextComposer {
        let list = ChatTextComposer()
        for entry in entries {
            guard case let .record(member) = entry, let index = member["index"]?.asInt, peerIds.indices.contains(index),
                  let peer = message.peers[peerIds[index]] else { continue }
            let range = list.append(string: peer.displayTitle, color: grayTextColor, font: .medium(theme.fontSize))
            guard range.location != NSNotFound else { continue }
            let link = inAppLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
            list.add(link: link, for: range, color: grayTextColor)
            if let leading = member["leading"]?.asString, !leading.isEmpty {
                list.insert(ChatTextComposer(leading), at: range.location)
            }
            if let trailing = member["trailing"]?.asString, !trailing.isEmpty {
                list.append(string: trailing, color: grayTextColor, font: .normal(theme.fontSize))
            }
        }
        return list
    }
}
