import PlatformServices; import TelegramCore; import TelegramRust

package enum ComposerSuggestions {
    package static func hashtags(_ recent: [String], query: String) -> [String] {
        let query = query.lowercased()
        return recent.filter { $0.lowercased().hasPrefix(query) }
    }

    package static func commands<Command>(_ commands: [Command], query: String, text: (Command) -> String) -> [Command] {
        let query = query.lowercased()
        return commands.filter { text($0).hasPrefix(query) }
    }

    package static func matches(_ peer: EngineRawPeer, query: String) -> Bool { peer.indexName.matchesByTokens(query) || peer.addressName?.lowercased().hasPrefix(query) == true }

    package static func ordered(_ members: [EngineRawPeer], latestAuthors: [EnginePeer.Id], first: EnginePeer.Id?, title: (EngineRawPeer) -> String) -> [EngineRawPeer] {
        guard !members.isEmpty else { return members }; let recent = Set(latestAuthors), titles = members.map { recent.contains($0.id) ? "" : title($0) }
        if titles.allSatisfy({ $0.utf8.allSatisfy { $0 < 128 } }) {
            var input = [UInt8](), result = [Int64](repeating: 0, count: members.count)
            input.append(littleEndian: Int64(members.count))
            input.append(littleEndian: Int64(latestAuthors.count))
            input.append(littleEndian: Int64(first == nil ? 0 : 1))
            input.append(littleEndian: first?.toInt64() ?? 0)
            for id in latestAuthors {
                input.append(littleEndian: id.toInt64())
            }
            for (index, peer) in members.enumerated() {
                input.append(littleEndian: peer.id.toInt64())
                input.append(littleEndian: Int64(titles[index].utf8.count))
                input.append(contentsOf: titles[index].lowercased().utf8)
            }
            let status = telegram_mention_prepared_order(0, input, input.count, &result, result.count * 8)
            if status == TELEGRAM_RUST_DONE, result.allSatisfy({ members.indices.contains(Int($0)) }) { return result.map { members[Int($0)] } }
        }
        let places = Dictionary(latestAuthors.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { place, _ in place })
        var indices = members.indices.sorted { let a = places[members[$0].id] ?? Int.max, b = places[members[$1].id] ?? Int.max; return a == b ? a == Int.max && SystemLanguage.compare(titles[$0], titles[$1]) == .orderedAscending : a < b }
        if let first, let index = indices.firstIndex(where: { members[$0].id == first }) { indices.insert(indices.remove(at: index), at: 0) }
        return indices.map { members[$0] }
    }

    package static func mentions(members: [EngineRawPeer], recentBots: [(EngineRawPeer, Double)], pairedBot: EngineRawPeer?, query: String, account: EnginePeer.Id, isChannel: Bool, title: (EngineRawPeer) -> String) -> [EngineRawPeer] {
        let query = query.lowercased()
        let bots = recentBots.filter { $0.1 >= 0.14 && matches($0.0, query: query) }.map(\.0)
        let people = members.filter { peer in
            guard peer.id != account, !title(peer).isEmpty else { return false }
            if isChannel, let user = peer as? TelegramUser, user.botInfo?.inlinePlaceholder == nil { return false }
            return offers(peer, query: query)
        }
        return PairedInlineBotMention.merge(paired: pairedBot, recent: bots, participants: people, query: query, id: { $0.id }, username: { $0.addressName }, nameMatches: { $0.indexName.matchesByTokens(query) })
    }

    package static func searchedMentions(members: [EngineRawPeer], chats: [EngineRawPeer], account: EngineRawPeer?, query: String, includesNameless: Bool, includesInlineBots: Bool, excluded: EnginePeer.Id?, isDeleted: (EngineRawPeer) -> Bool) -> [EngineRawPeer] {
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

    private static func offers(_ peer: EngineRawPeer, query: String) -> Bool { matches(peer, query: query) || (peer.addressName == nil && query.isEmpty) }
}
