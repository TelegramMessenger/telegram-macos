import Foundation
import ChatCore
import ChatModeTypes
import TelegramCore
import Postbox
import LoomCore
import Strings
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func memberText(_ action: TelegramMediaActionType) {
        let author = Value.string(authorName)
        let byAccount = Value.bool(authorId == context.peerId)
        let font = LoomFont.normal(theme.fontSize)
        switch action {
        case let .addedMembers(peerIds), let .removedMembers(peerIds):
            let adding: Bool
            if case .addedMembers = action { adding = true } else { adding = false }
            let eventAuthor = adding ? authorId : message.author?.id
            let plan = ChatServicePresentation.record("memberChange", [
                "adding": .bool(adding), "author": author,
                "authorId": eventAuthor.map { .string("\($0.toInt64())") } ?? .null,
                "members": servicePeerFacts(peerIds)
            ])
            guard let text = plan?["text"]?.asString else { return }
            composer.append(string: text, color: grayTextColor, font: font)
            composer.append(serviceMemberLinks(plan?["members"]?.asList ?? [], peerIds: peerIds))
            linkAuthorName()
        case .joinedByLink:
            appendMemberNotice(["kind": .string("joinedByLink"), "author": author])
        case .peerJoined:
            appendMemberNotice(["kind": .string("joinedTelegram"), "author": author])
        case .joinedByRequest:
            appendMemberNotice([
                "kind": .string("joinedByRequest"), "author": author, "byAccount": byAccount,
                "channel": .bool(message.peers[message.id.peerId]?.isChannel == true)
            ])
        case .joinedChannel:
            let recommendations = entry.additionalData.recommendedChannels
            let plan = ChatServicePresentation.record("joinedChannel", [
                "recommended": .int(recommendations?.channels.count ?? 0), "hidden": .bool(recommendations?.isHidden == true)
            ])
            if let text = plan?["text"]?.asString { composer.append(string: text, color: grayTextColor, font: font) }
            if plan?["suggest"]?.isTruthy == true { suggestChannelsData = recommendations }
        case let .communityChanged(communityId):
            let community = communityId.flatMap { message.peers[$0] as? TelegramCommunity }
            let added = message.peers[message.id.peerId]
            let channel: Bool
            if let added = added as? TelegramChannel, case .broadcast = added.info { channel = true } else { channel = false }
            let plan = ChatServicePresentation.record("communityChanged", [
                "title": community.map { .string($0.title) } ?? .null, "linked": .bool(communityId != nil),
                "author": author, "byAccount": byAccount, "bot": .bool((added as? TelegramUser)?.botInfo != nil), "channel": .bool(channel)
            ])
            guard let text = plan?["text"]?.asString else { return }
            if plan?["asset"]?.isTruthy == true, let communityId {
                communityChangedData = .init(text: text, communityId: communityId)
            } else {
                composer.append(string: text, color: grayTextColor, font: font)
            }
        case .joinedViaCommunity:
            let plan = ChatServicePresentation.record("joinedViaCommunity", ["author": author, "byAccount": byAccount])
            guard let text = plan?["text"]?.asString else { return }
            composer.append(string: text, color: grayTextColor, font: font)
            if plan?["linkAuthor"]?.isTruthy == true { linkAuthorName() }
        case let .groupCreatorChange(change):
            let target = message.peers[change.targetPeerId]?.displayTitle ?? ""
            if let text = ChatServicePresentation.text("creatorChanged", ["pending": .bool(change.kind == .pending), "author": author, "target": .string(target)]) {
                appendLinkingAuthor(text, color: grayTextColor, font: .normal(.text))
                linkPeer(change.targetPeerId, range: composer.string.nsstring.range(of: target))
            }
        default:
            break
        }
    }

    private func appendMemberNotice(_ facts: [String: Value]) {
        if let text = ChatServicePresentation.text("memberNotice", facts) {
            appendLinkingAuthor(text, color: grayTextColor, font: .normal(theme.fontSize))
        }
    }

    func servicePeerFacts(_ peerIds: [PeerId]) -> Value {
        .list(peerIds.enumerated().map { index, id in
            .record(["index": .int(index), "id": .string("\(id.toInt64())"), "available": .bool(message.peers[id] != nil)])
        })
    }

    func serviceMemberLinks(_ entries: [Value], peerIds: [PeerId]) -> ChatTextComposer {
        let list = ChatTextComposer()
        for entry in entries {
            guard case let .record(member) = entry, let index = member["index"]?.asInt, peerIds.indices.contains(index),
                  let peer = message.peers[peerIds[index]] else { continue }
            let range = list.append(string: peer.displayTitle, color: grayTextColor, font: .medium(theme.fontSize))
            guard range.location != NSNotFound else { continue }
            let link = ChatHistoryLink.peerInfo(link: "", peerId: peer.id, action: nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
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
