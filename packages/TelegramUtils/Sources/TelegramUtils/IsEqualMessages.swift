import TelegramCore



public func isEqualMessages(_ lhsMessage: EngineRawMessage, _ rhsMessage: EngineRawMessage) -> Bool {

    // Same instance → identical by definition. Hits often when the same
    // Message reference reappears in two diffs.
    if lhsMessage === rhsMessage {
        return true
    }

    // Cheapest discriminators first — id and stableVersion catch almost every
    // real "messages differ" case in one Int compare.
    if lhsMessage.id != rhsMessage.id {
        return false
    }
    if lhsMessage.stableVersion != rhsMessage.stableVersion || lhsMessage.flags != rhsMessage.flags {
        return false
    }

    if lhsMessage.derivedDataAttribute?.data != rhsMessage.derivedDataAttribute?.data {
        return false
    }
    if lhsMessage.forwardVideoTimestampAttribute?.timestamp != rhsMessage.forwardVideoTimestampAttribute?.timestamp {
        return false
    }

    guard lhsMessage.media.elementsEqual(rhsMessage.media, by: { $0.isEqual(to: $1) }),
          equalEntries(lhsMessage.associatedMessages, rhsMessage.associatedMessages, by: isEqualMessages),
          lhsMessage.associatedStories.count == rhsMessage.associatedStories.count,
          lhsMessage.associatedStories.allSatisfy({ id, story in
              rhsMessage.associatedStories[id].map { $0 == story || $0.get(Stories.StoredItem.self) == story.get(Stories.StoredItem.self) } == true
          }) else { return false }
    return equalEntries(lhsMessage.peers, rhsMessage.peers) { $0.displayTitle == $1.displayTitle }
}

private func equalEntries<Key: Hashable, Item>(_ lhs: EngineSimpleDictionary<Key, Item>, _ rhs: EngineSimpleDictionary<Key, Item>, by equal: (Item, Item) -> Bool) -> Bool {
    guard lhs.count == rhs.count else { return false }
    if lhs.count == 0 { return true }
    var index: [Key: Item] = [:]
    index.reserveCapacity(lhs.count)
    for (key, value) in lhs {
        index[key] = value
    }
    for (key, value) in rhs {
        guard let other = index[key], equal(other, value) else { return false }
    }
    return true
}
