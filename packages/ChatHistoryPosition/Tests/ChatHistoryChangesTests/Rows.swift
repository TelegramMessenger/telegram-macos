import ChatHistoryChanges

typealias Row = HistoryChangeRow<Int>
typealias Event = HistoryChangeEvent<Int>

func incoming(_ id: Int, height: Double = 40, group: Int64? = nil, content: Int64 = 0, attributes: Int64 = 0) -> Row {
    Row(id: id, kind: .message, direction: .incoming, delivery: .none, groupKey: group, contentRevision: content, attributeRevision: attributes, height: height)
}

func outgoing(_ id: Int, _ delivery: HistoryRowDelivery = .sent, height: Double = 40, replaces: Int? = nil) -> Row {
    Row(id: id, kind: .message, direction: .outgoing, delivery: delivery, height: height, replaces: replaces)
}

func service(_ id: Int, height: Double = 30) -> Row {
    Row(id: id, kind: .service, height: height)
}

func dateHeader(_ id: Int) -> Row {
    Row(id: id, kind: .dateHeader, height: 30)
}

func separator(_ id: Int) -> Row {
    Row(id: id, kind: .separator, height: 30)
}

func placeholder(_ id: Int, height: Double = 40) -> Row {
    Row(id: id, kind: .placeholder, direction: .incoming, height: height)
}

func accessory(_ id: Int, height: Double = 40) -> Row {
    Row(id: id, kind: .accessory, height: height)
}

func history(_ newest: Int, count: Int) -> [Row] {
    (0 ..< count).map { incoming(newest - $0) }
}

func classify(_ previous: [Row], _ next: [Row], visible: Set<Int>, following: Bool = true, containsNewest: Bool = true) -> HistoryChanges<Int> {
    HistoryChangeClassifier.classify(previous: previous, next: next,
                                     viewport: HistoryChangeViewport(visible: visible, anchor: nil, following: following, containsNewest: containsNewest))
}
