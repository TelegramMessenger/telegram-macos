@testable import AssistantRules

struct QueueChange: AssistantQueueChange, Equatable {
    static var revisions = 0

    let revision: String
    let text: String?

    init(text: String?) {
        QueueChange.revisions += 1
        self.revision = "change-\(QueueChange.revisions)"
        self.text = text
    }
}

struct QueueOffer: AssistantQueueOffer, Equatable {
    let after: String
    var turn: String?
    var change: QueueChange?

    init(after: String) {
        self.after = after
    }

    init(after: String, turn: String?, change: QueueChange? = nil) {
        self.after = after
        self.turn = turn
        self.change = change
    }
}

struct QueueDelivery: AssistantQueueDelivery, Equatable {
    let token: String
    let order: Int32
    var typed: String?
    let plan: Bool
    let file: String?
    var native: QueueOffer?
    var attempted = false

    init(token: String, order: Int32, typed: String? = nil, plan: Bool = false, file: String? = nil) {
        self.token = token
        self.order = order
        self.typed = typed
        self.plan = plan
        self.file = file
    }
}

struct QueueRecord: AssistantQueueRecord, Equatable {
    var id: Int32
    var text: String
    var delivery: QueueDelivery?
}

struct QueueTurn: AssistantQueueTurn, Equatable {
    var id: String
    var clientTurn: String?
    var state = "running"
    var delivered: String?
}

final class QueueStore: AssistantQueueStore {
    private(set) var records: [QueueRecord] = []
    var persistent = true
    var isStorageAvailable = true
    var failsToSave = false
    private(set) var hasUnsavedRecords = false
    private(set) var flushes = 0
    private var lastId: Int32 = 0

    @discardableResult
    func append(_ text: String, _ delivery: QueueDelivery? = nil) -> QueueRecord {
        lastId += 1
        records.append(QueueRecord(id: lastId, text: text, delivery: delivery))
        hasUnsavedRecords = true
        return records[records.count - 1]
    }

    @discardableResult
    func wait(_ text: String, order: Int32, plan: Bool = false, file: String? = nil, attempted: Bool = false, native: QueueOffer? = nil) -> QueueRecord {
        var delivery = QueueDelivery(token: "t\(order)", order: order, typed: text, plan: plan, file: file)
        delivery.attempted = attempted
        delivery.native = native
        return append(text, delivery)
    }

    func update(id: Int32, _ change: (inout QueueRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
        hasUnsavedRecords = true
    }

    func remove(ids: Set<Int32>) {
        records.removeAll { ids.contains($0.id) }
        hasUnsavedRecords = true
    }

    func flush() {
        flushes += 1
        if !failsToSave { hasUnsavedRecords = false }
    }

    func beginDelivery(_ token: String) -> [QueueRecord] {
        let batch = records.filter { $0.delivery?.token == token }
        records.removeAll { $0.delivery?.token == token }
        for record in batch {
            var delivery = record.delivery
            delivery?.attempted = true
            append(record.text, delivery)
        }
        flush()
        return Array(records.suffix(batch.count))
    }

    subscript(id: Int32) -> QueueRecord? {
        records.first { $0.id == id }
    }
}
