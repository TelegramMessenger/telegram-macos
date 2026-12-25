import Foundation

package struct HTMLWidgetIdentity<Context: Equatable>: Equatable {
    private let context: Context?
    private let width: Int32
    private let height: Int32
    private let payload: Data
    private let isCopy: Bool
    private let canQuery: Bool
    private let backgroundQuery: Bool
    private let widgetId: Int64?

    package init(context: Context?, width: Int32 = 0, height: Int32 = 0, payload: Data, isCopy: Bool = false, canQuery: Bool, backgroundQuery: Bool, widgetId: Int64? = nil) {
        (self.context, self.width, self.height, self.payload) = (context, width, height, payload)
        (self.isCopy, self.canQuery, self.backgroundQuery, self.widgetId) = (isCopy, canQuery, backgroundQuery, widgetId)
    }
}

package struct HTMLWidgetCache<Key: Hashable, Identity: Equatable, State> {
    private var entries: [Key: (identity: Identity, state: State)] = [:]
    private var order: [Key] = []
    private let capacity: Int

    package init(capacity: Int) {
        self.capacity = max(0, capacity)
    }

    package var newestFirst: [(key: Key, state: State)] {
        order.reversed().compactMap { key in entries[key].map { (key, $0.state) } }
    }

    package mutating func use(_ key: Key, _ identity: Identity) -> State? {
        guard let entry = entries[key], entry.identity == identity else {
            return nil
        }
        moveToEnd(key)
        return entry.state
    }

    package mutating func insert(_ state: State, _ key: Key, _ identity: Identity) -> [State] {
        var removed = [entries.updateValue((identity, state), forKey: key)]
        moveToEnd(key)
        while order.count > capacity {
            removed.append(entries.removeValue(forKey: order.removeFirst()))
        }
        return removed.compactMap { $0?.state }
    }

    private mutating func moveToEnd(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}
