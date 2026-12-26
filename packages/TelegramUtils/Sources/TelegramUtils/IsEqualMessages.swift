import TelegramCore

import Postbox


public func isEqualMessages(_ lhsMessage: Message, _ rhsMessage: Message) -> Bool {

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
    if lhsMessage.stableVersion != rhsMessage.stableVersion {
        return false
    }

    if lhsMessage.derivedDataAttribute?.data != rhsMessage.derivedDataAttribute?.data {
        return false
    }
    if lhsMessage.forwardVideoTimestampAttribute?.timestamp != rhsMessage.forwardVideoTimestampAttribute?.timestamp {
        return false
    }

    // `media` is a plain `[Media]`, indexed access is O(1).
    if lhsMessage.media.count != rhsMessage.media.count {
        return false
    }
    for i in 0 ..< lhsMessage.media.count {
        if !lhsMessage.media[i].isEqual(to: rhsMessage.media[i]) {
            return false
        }
    }

    guard equalEntries(lhsMessage.associatedMessages, rhsMessage.associatedMessages, by: isEqualMessages) else {
        return false
    }

    // `associatedStories` is already a real `[StoryId: CodableEntry]`, so
    // subscript is O(1). Keep the existing structure but skip the iteration
    // entirely when both are empty.
    let lhsStoriesCount = lhsMessage.associatedStories.count
    if lhsStoriesCount != rhsMessage.associatedStories.count {
        return false
    }
    if lhsStoriesCount > 0 {
        for (storyId, lhsAssociatedStory) in lhsMessage.associatedStories {
            guard let rhsAssociatedStory = rhsMessage.associatedStories[storyId] else {
                return false
            }
            // Fast path: the underlying CodableEntry data hasn't changed.
            if lhsAssociatedStory == rhsAssociatedStory {
                continue
            }
            let lhsStory = lhsAssociatedStory.get(Stories.StoredItem.self)
            let rhsStory = rhsAssociatedStory.get(Stories.StoredItem.self)
            if lhsStory != rhsStory {
                return false
            }
        }
    }

    return equalEntries(lhsMessage.peers, rhsMessage.peers) { $0.displayTitle == $1.displayTitle }
}

private func equalEntries<Key: Hashable, Item>(_ lhs: SimpleDictionary<Key, Item>, _ rhs: SimpleDictionary<Key, Item>, by equal: (Item, Item) -> Bool) -> Bool {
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
