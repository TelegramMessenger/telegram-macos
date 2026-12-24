import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

extension ClientSample {
    static let postSearches = TelegramGlobalPostSearchState(totalFreeSearches: 10, remainingFreeSearches: 9, price: StarsAmount(value: 10, nanos: 0), unlockTimestamp: nil)
    static let suggestedChannels: [ClientSearchDirectory.Entry] = [(ClientSampleChannels.suggestion(21, "Harbour Log", username: "harbour_log_sample"), 18_400), (ClientSampleChannels.suggestion(22, "Slow Maps", username: "slow_maps_sample"), 5_210)]
    static let appLists: ClientSearchDirectory.Lists = {
        let apps = [("Tide Table", 41_200), ("Paper Chess", 128_000), ("Knot Trainer", 9_300), ("Star Atlas", 76_500), ("Bus Bingo", 3_100), ("Loaf Timer", 22_800), ("Field Notes", 15_700), ("Tile Garden", 64_000)].enumerated().map { app(Int64(2101 + $0), $1.0, $1.1) }
        return ClientSearchDirectory.Lists(own: Array(apps.prefix(6)), suggested: Array(apps.suffix(4)))
    }()

    private static func app(_ id: Int64, _ name: String, _ users: Int32) -> ClientSearchDirectory.Entry {
        (TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: .personal(id), firstName: name, lastName: nil, username: name.lowercased().replacingOccurrences(of: " ", with: "_") + "_bot", phone: nil,
                      photo: [], botInfo: BotUserInfo(flags: [.hasWebApp], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                      profileBackgroundEmojiId: nil, subscriberCount: users, verificationIconFileId: nil), users)
    }

    static func search(_ postbox: Postbox, _ query: ClientSearchQuery, after cursor: ClientSearchCursor?) -> Signal<ClientSearchPage, NoError> {
        let location = query.location, text = query.text.lowercased()
        var count = 40
        if case let .sample(shown)? = cursor { count += shown }
        return postbox.transaction { transaction in
            var found: [Message] = []
            for id in transaction.chatListGetAllPeerIds() where covers(location, transaction.getPeer(id)) {
                transaction.withAllMessages(peerId: id, namespace: Namespaces.Message.Cloud) { message in
                    if matches(location, message), text.isEmpty || words(message).lowercased().contains(text) { found.append(message) }
                    return true
                }
            }
            found.sort { $0.index > $1.index }
            return ClientSearchPage(messages: Array(found.prefix(count)), next: count < found.count ? .sample(count) : nil, total: found.count)
        }
    }

    private static func words(_ message: Message) -> String {
        ([message.text] + message.media.compactMap { ($0 as? TelegramMediaFile)?.fileName }).joined(separator: "\n")
    }

    private static func covers(_ location: SearchMessagesLocation, _ peer: Peer?) -> Bool {
        guard let peer else { return false }
        var isChannel = false
        if case .broadcast? = (peer as? TelegramChannel)?.info { isChannel = true }
        switch location {
        case let .peer(id, _, _, _, _, _, _): return id == peer.id
        case let .general(scope, _, _, _, _, _, _):
            switch scope {
            case .privateChats: return peer is TelegramUser
            case .groups: return peer is TelegramGroup || (peer is TelegramChannel && !isChannel)
            case .channels, .globalPosts: return isChannel
            default: return true
            }
        case .sentMedia: return true
        }
    }

    private static func matches(_ location: SearchMessagesLocation, _ message: Message) -> Bool {
        switch location {
        case let .peer(_, _, tags, _, thread, _, _): return (thread == nil || message.threadId == thread) && message.tags.isSuperset(of: tags ?? [])
        case let .general(_, _, tags, _, _, _, _), let .sentMedia(tags): return message.tags.isSuperset(of: tags ?? [])
        }
    }
}

extension ClientSample {
    private static let words: [(word: String, emoji: [String])] = [("smile", ["😀", "😄", "😊", "🙂"]), ("fire", ["🔥", "🚒"]), ("duck", ["🦆"]), ("thumbs", ["👍", "👎"])]

    static func emoji(_ query: String) -> [String] { words.filter { $0.word.hasPrefix(query.lowercased()) }.flatMap(\.emoji) }
}
