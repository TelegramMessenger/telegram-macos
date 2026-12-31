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
        let font = presentation.fonts.normal(theme.fontSize)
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
            guard let text = plan?["text"]?.asString else { return }
            if plan?["asset"]?.isTruthy == true, let communityId {
                communityChangedData = .init(text: text, communityId: communityId)
            } else {
                composer.append(string: text, color: grayTextColor, font: font)
            }
        default:
            let mark = UUID().uuidString
            var people: [(name: String, id: EnginePeer.Id?)] = []
            func token(_ name: String, _ id: EnginePeer.Id?) -> String {
                people.append((name, id))
                return "\(mark)\(people.count - 1)\(mark)"
            }
            let sentence = ChatServicePresentation.members(action, in: message, by: token(authorName, authorId), byAccount: byAccount) { ids in
                ids.compactMap { message.peers[$0] }.map { token($0.displayTitle, $0.id) }.joined(separator: ", ")
            }
            var plain = font
            if case .groupCreatorChange = action { plain = .normal(.text) }
            for (index, part) in (sentence ?? "").components(separatedBy: mark).enumerated() {
                if index % 2 == 0 {
                    composer.append(string: part, color: grayTextColor, font: plain)
                } else if let person = Int(part).map({ people[$0] }), let id = person.id {
                    linkPeer(id, range: composer.append(string: person.name, color: grayTextColor, font: font))
                }
            }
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
