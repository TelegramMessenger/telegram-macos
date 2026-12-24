import Postbox
import TelegramCore

package enum ComposerSuggestions {
    package static func hashtags(_ recent: [String], query: String) -> [String] {
        let query = query.lowercased()
        return recent.filter { $0.lowercased().hasPrefix(query) }
    }

    package static func commands<Command>(_ commands: [Command], query: String, text: (Command) -> String) -> [Command] {
        let query = query.lowercased()
        return commands.filter { text($0).hasPrefix(query) }
    }

    package static func matches(_ peer: Peer, query: String) -> Bool {
        peer.indexName.matchesByTokens(query) || peer.addressName?.lowercased().hasPrefix(query) == true
    }

    package static func ordered(_ members: [Peer], latestAuthors: [PeerId], first: PeerId?, title: (Peer) -> String) -> [Peer] {
        let places = Dictionary(latestAuthors.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { place, _ in place })
        var sorted = members.sorted { lhs, rhs in
            switch (places[lhs.id], places[rhs.id]) {
            case let (lhsPlace?, rhsPlace?): return lhsPlace < rhsPlace
            case (nil, _?): return false
            case (_?, nil): return true
            case (nil, nil): return title(lhs) < title(rhs)
            }
        }
        if let first, let index = sorted.firstIndex(where: { $0.id == first }) {
            sorted.insert(sorted.remove(at: index), at: 0)
        }
        return sorted
    }

    package static func mentions(members: [Peer], recentBots: [(Peer, Double)], pairedBot: Peer?, query: String, account: PeerId, isChannel: Bool, title: (Peer) -> String) -> [Peer] {
        let query = query.lowercased()
        let bots = recentBots.filter { $0.1 >= 0.14 && matches($0.0, query: query) }.map(\.0)
        let people = members.filter { peer in
            guard peer.id != account, !title(peer).isEmpty else { return false }
            if isChannel, let user = peer as? TelegramUser, user.botInfo?.inlinePlaceholder == nil { return false }
            return offers(peer, query: query)
        }
        return PairedInlineBotMention.merge(paired: pairedBot, recent: bots, participants: people, query: query, id: { $0.id }, username: { $0.addressName }, nameMatches: { $0.indexName.matchesByTokens(query) })
    }

    package static func searchedMentions(members: [Peer], chats: [Peer], account: Peer?, query: String, includesNameless: Bool, includesInlineBots: Bool, excluded: PeerId?, isDeleted: (Peer) -> Bool) -> [Peer] {
        let query = query.lowercased()
        var peers = members
        if let account, !peers.contains(where: { $0.id == account.id }) { peers.insert(account, at: 0) }
        return (peers + chats).filter { peer in
            if !includesNameless, peer.addressName?.isEmpty != false { return false }
            if peer.id == excluded { return false }
            if !includesInlineBots, (peer as? TelegramUser)?.botInfo?.inlinePlaceholder != nil { return false }
            return !isDeleted(peer) && offers(peer, query: query)
        }
    }

    private static func offers(_ peer: Peer, query: String) -> Bool {
        matches(peer, query: query) || (peer.addressName == nil && query.isEmpty)
    }
}
