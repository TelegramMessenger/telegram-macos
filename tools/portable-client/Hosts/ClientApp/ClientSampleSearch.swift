import Postbox
import SwiftSignalKit
import TelegramCore

extension ClientSample {
    static func tagged(_ message: StoreMessage) -> StoreMessage {
        let entities = message.attributes.lazy.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities
        let (tags, globalTags) = tagsForStoreMessage(incoming: message.flags.contains(.Incoming), attributes: message.attributes, media: message.media, textEntities: entities, isPinned: false)
        return StoreMessage(id: message.id, customStableId: message.customStableId, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: message.flags,
                            tags: tags, globalTags: globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo, authorId: message.authorId, text: message.text, attributes: message.attributes, media: message.media)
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
        func fits(_ tags: MessageTags?, _ first: Int32?, _ last: Int32?) -> Bool {
            message.tags.isSuperset(of: tags ?? []) && message.timestamp >= first ?? 0 && message.timestamp <= last ?? .max
        }
        switch location {
        case let .peer(_, sender, tags, _, _, first, last): return (sender == nil || message.author?.id == sender) && fits(tags, first, last)
        case let .general(_, _, tags, first, last, _, _): return fits(tags, first, last)
        case let .sentMedia(tags): return fits(tags, nil, nil)
        }
    }
}
