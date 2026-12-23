import Postbox
import SwiftSignalKit
import TelegramCore

extension ClientSample {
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
            return ClientSearchPage(messages: Array(found.prefix(count)), next: count < found.count ? .sample(count) : nil)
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
            case .channels: return isChannel
            default: return true
            }
        case .sentMedia: return true
        }
    }

    private static func matches(_ location: SearchMessagesLocation, _ message: Message) -> Bool {
        switch location {
        case let .peer(_, _, tags, _, _, _, _), let .general(_, _, tags, _, _, _, _), let .sentMedia(tags): return message.tags.isSuperset(of: tags ?? [])
        }
    }
}

extension ClientSample {
    private static let words: [(word: String, emoji: [String])] = [("smile", ["😀", "😄", "😊", "🙂"]), ("fire", ["🔥", "🚒"]), ("duck", ["🦆"]), ("thumbs", ["👍", "👎"])]

    static func emoji(_ query: String) -> [String] { words.filter { $0.word.hasPrefix(query.lowercased()) }.flatMap(\.emoji) }
}
