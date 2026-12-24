import Foundation

package enum PairedInlineBotMention {
    static func matches(query: String, username: String?, nameMatches: Bool) -> Bool {
        let query = query.lowercased()
        if query.isEmpty || nameMatches {
            return true
        }
        guard let username = username?.lowercased(), !username.isEmpty else {
            return false
        }
        return username.hasPrefix(query)
    }

    package static func merge<T, ID: Hashable>(paired: T?, recent: [T], participants: [T], query: String, id: (T) -> ID, username: (T) -> String?, nameMatches: (T) -> Bool) -> [T] {
        guard let paired, matches(query: query, username: username(paired), nameMatches: nameMatches(paired)) else {
            return recent + participants
        }
        let pairedId = id(paired)
        return [paired] + recent.filter { id($0) != pairedId } + participants.filter { id($0) != pairedId }
    }
}
