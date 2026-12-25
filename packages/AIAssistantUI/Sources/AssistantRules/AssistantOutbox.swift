import Foundation

public final class AssistantOutbox<Store: AssistantQueueStore> {
    public typealias Record = Store.Record
    public typealias Delivery = Record.Delivery
    public typealias File = Delivery.File
    public typealias Change = Delivery.Native.Change

    public let history: Store
    public private(set) var active: String?
    private var heldFiles: String?
    private var reportedFiles: String?

    public init(history: Store) {
        self.history = history
    }

    public var first: Delivery? {
        history.records.compactMap(\.delivery).min { $0.order < $1.order }
    }

    public var queued: [Record] {
        history.records.filter { $0.delivery != nil }.sorted {
            ($0.delivery?.order ?? 0, $0.id) < ($1.delivery?.order ?? 0, $1.id)
        }
    }

    public func nextNativeOffer(after predecessor: String) -> (record: Record, after: String)? {
        var after = predecessor
        for record in queued {
            guard let delivery = record.delivery else { continue }
            if let turn = delivery.native?.turn {
                after = turn
                continue
            }
            guard delivery.file == nil, !delivery.plan, !record.text.hasPrefix("/"), !delivery.attempted || delivery.native != nil else { return nil }
            return (record, delivery.native?.after ?? after)
        }
        return nil
    }

    public func removable(_ ids: Set<Int32>) -> Set<Int32> {
        ids.subtracting(activeIds).filter { !changeNative($0, text: nil) }
    }

    public func enqueue(_ items: [(text: String, file: File?)], typed: String?, plan: Bool, append: (_ text: String, _ delivery: Delivery, _ isFirst: Bool) -> Record) -> [Record] {
        let token = UUID().uuidString.lowercased()
        let order = (history.records.compactMap { $0.delivery?.order }.max() ?? 0) + 1
        let records = items.enumerated().map { index, item in
            append(item.text, Delivery(token: token, order: order, typed: typed, plan: plan, file: item.file), index == 0)
        }
        history.flush()
        if history.persistent, history.hasUnsavedRecords {
            history.remove(ids: Set(records.map(\.id)))
            return []
        }
        return records
    }

    public func begin(online: Bool, compacting: Bool, pending: Int) -> [Record] {
        guard online, !compacting, pending == 0, active == nil, let head = first else { return [] }
        active = head.token
        let records = history.beginDelivery(head.token)
        if history.hasUnsavedRecords {
            release(head.token)
            return []
        }
        return records
    }

    public func claim(_ token: String) -> Bool {
        guard active == nil, first?.token == token else { return false }
        active = token
        return true
    }

    public func finish(_ token: String) {
        if reportedFiles == token { reportedFiles = nil }
        for record in history.records where record.delivery?.token == token {
            history.update(id: record.id) { $0.delivery = nil }
        }
        history.flush()
        release(token)
    }

    public func release(_ token: String) {
        if active == token { active = nil }
    }

    private var activeIds: Set<Int32> {
        guard let active else { return [] }
        return Set(history.records.filter { $0.delivery?.token == active }.map(\.id))
    }

    public func changeNative(_ id: Int32, text: String?) -> Bool {
        guard let record = history.records.first(where: { $0.id == id }), record.delivery?.native != nil else { return false }
        history.update(id: id) { $0.delivery?.native?.change = .init(text: text) }
        history.flush()
        return true
    }

    public func resolveChange(_ id: Int32, change: Change, applied: Bool) {
        if applied, change.text == nil {
            history.remove(ids: [id])
        } else {
            history.update(id: id) { record in
                if applied, let text = change.text {
                    record.text = text
                    record.delivery?.typed = text
                }
                if record.delivery?.native?.change?.revision == change.revision { record.delivery?.native?.change = nil }
            }
        }
        history.flush()
    }

    public func edit(_ id: Int32, text: String) -> Bool {
        guard let record = history.records.first(where: { $0.id == id }), let delivery = record.delivery else { return false }
        if delivery.token != active && (!text.isEmpty || delivery.file != nil) {
            if changeNative(id, text: text) { return true }
            history.update(id: id) {
                $0.text = text
                $0.delivery?.typed = text
            }
            history.flush()
        }
        return true
    }
}

extension AssistantOutbox {
    public enum Step {
        case wait
        case change(Record, turn: String, Change)
        case offer(Record, after: String)
        case check(Delivery)
        case deliver
    }

    public enum Recovery<Turn> {
        case restart
        case queued(turn: String)
        case delivered(turn: String)
        case adopt(Turn)
        case offer(Record, after: String)
        case deliver
    }

    public enum Failure {
        case unrelated, final, retry
    }

    public func step(compacting: Bool, answering: Bool, checksTurns: Bool, parent: () -> String?) -> Step {
        guard active == nil, history.isStorageAvailable, let head = first else { return .wait }
        if let changed = queued.first(where: { $0.delivery?.native?.change != nil }), let native = changed.delivery?.native {
            if let turn = native.turn, let change = native.change { return .change(changed, turn: turn, change) }
            return .offer(changed, after: native.after)
        }
        guard !compacting else { return .wait }
        if answering {
            guard let offer = parent().flatMap(nextNativeOffer) else { return .wait }
            return .offer(offer.record, after: offer.after)
        }
        guard heldFiles != head.token else { return .wait }
        return head.attempted && checksTurns ? .check(head) : .deliver
    }

    public func recover<Turn: AssistantQueueTurn>(_ head: Delivery, listed: [Turn]) -> Recovery<Turn> {
        guard first?.token == head.token else { return .restart }
        if let known = listed.first(where: { $0.clientTurn == head.token }) {
            if known.state == "queued", head.native != nil { return .queued(turn: known.id) }
            return known.delivered == "message" ? .delivered(turn: known.id) : .adopt(known)
        }
        if let record = history.records.first(where: { $0.delivery?.token == head.token }), let native = record.delivery?.native {
            return .offer(record, after: native.after)
        }
        return .deliver
    }

    public func offer(_ record: Record, after: String) -> Bool {
        if record.delivery?.native == nil {
            history.update(id: record.id) {
                $0.delivery?.attempted = true
                $0.delivery?.native = .init(after: after)
            }
        }
        history.flush()
        return !history.hasUnsavedRecords
    }

    public func accept(_ token: String, turn: String) {
        guard let record = history.records.first(where: { $0.delivery?.token == token }), record.delivery?.native?.turn != turn else { return }
        history.update(id: record.id) { $0.delivery?.native?.turn = turn }
        history.flush()
    }

    public func returnToLocal(_ id: Int32) {
        if let change = history.records.first(where: { $0.id == id })?.delivery?.native?.change {
            resolveChange(id, change: change, applied: true)
        }
        history.update(id: id) { $0.delivery?.native = nil }
        history.flush()
    }

    public func fail(_ token: String?, canReconnect: Bool) -> Failure {
        guard let token, active == token else { return .unrelated }
        guard canReconnect || !history.isStorageAvailable else { return .final }
        release(token)
        return .retry
    }

    public func holdFiles(_ token: String) -> Bool {
        release(token)
        heldFiles = token
        guard reportedFiles != token else { return false }
        reportedFiles = token
        return true
    }

    public func resumeFiles(_ token: String) -> Bool {
        guard heldFiles == token else { return false }
        heldFiles = nil
        return true
    }

    public func reconnected() {
        heldFiles = nil
    }
}
