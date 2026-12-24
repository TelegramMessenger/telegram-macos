import Foundation
import TelegramCore

public let inlineNextPageDelay: Double = 0.5

public func inlineRequestDelay(bot: String, query: String, after previous: (bot: String, query: String)?, isFirst: Bool) -> Double {
    let waits: Bool
    if let previous, previous.bot == bot {
        waits = previous.query.isEmpty == query.isEmpty
    } else {
        waits = isFirst
    }
    return waits ? 0.4 : 0
}

public extension ChatContextResultCollection {
    var nextPageOffset: String? {
        guard let nextOffset, !nextOffset.isEmpty else { return nil }
        return nextOffset
    }

    func withAdditionalCollection(_ collection: ChatContextResultCollection) -> ChatContextResultCollection {
        ChatContextResultCollection(botId: collection.botId, peerId: collection.peerId, query: collection.query, geoPoint: collection.geoPoint, queryId: collection.queryId, nextOffset: collection.nextOffset, presentation: collection.presentation, switchPeer: collection.switchPeer, webView: collection.webView, results: results + collection.results, cacheTimeout: collection.cacheTimeout)
    }
}
