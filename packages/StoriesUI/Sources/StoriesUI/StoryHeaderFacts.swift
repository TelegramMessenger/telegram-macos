import Foundation
import LoomCore
import Postbox
import TelegramCore

struct StoryHeaderFacts {
    let title: String
    let date: String
    let ringColor: String
    var repostName: String?
    var repostPeerId: PeerId?
    var authorName: String?
    var isBroadcasting = false
    var watchers: Int?

    func record(_ slice: StoryContentContextState.FocusedSlice, account: PeerId) -> LoomRecord {
        let item = slice.item.storyItem, isBot = (slice.peer._asPeer() as? TelegramUser)?.botInfo != nil
        var isLive = false
        if case .liveStream = item.media { isLive = true }
        return [
            "peerId": .string(String(slice.mediaPeer.id.toInt64())), "title": .string(title), "isSelf": .bool(account == slice.peer.id),
            "hasItemPeer": .bool(slice.item.itemPeer != nil), "hasDay": .bool(slice.item.dayCounters != nil),
            "position": slice.item.position.map { .int($0) } ?? .null, "total": .int(slice.totalCount),
            "date": .string(date), "edited": .bool(item.isEdited), "broadcasting": .bool(isBroadcasting), "watchers": watchers.map { .int($0) } ?? .null,
            "isBot": .bool(isBot), "isLive": .bool(isLive), "ringColor": .string(ringColor),
            "repostName": repostName.map { .string($0) } ?? .null, "repostId": repostPeerId.map { .string(String($0.toInt64())) } ?? .null,
            "authorName": authorName.map { .string($0) } ?? .null, "authorId": item.author.map { .string(String($0.id.toInt64())) } ?? .null,
            "canMute": .bool(item.media._asMedia() is TelegramMediaFile), "closeFriends": .bool(item.isCloseFriends),
            "selectedContacts": .bool(item.isSelectedContacts), "contacts": .bool(item.isContacts),
        ]
    }
}
