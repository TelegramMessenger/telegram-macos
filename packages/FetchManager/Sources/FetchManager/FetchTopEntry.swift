import Foundation

func fetchTopEntry<Id: Equatable, Key: Comparable>(afterUpdating id: Id, priority: Key?, isPaused: Bool, currentTop: (Id, Key)?) -> (Id, Key)? {
    guard let priority, !isPaused else {
        if let currentTop, currentTop.0 == id {
            return nil
        }
        return currentTop
    }
    guard let (topId, topPriority) = currentTop else {
        return (id, priority)
    }
    if priority < topPriority {
        return (id, priority)
    }
    if priority > topPriority && topId == id {
        return nil
    }
    return currentTop
}
