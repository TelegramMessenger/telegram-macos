import Foundation
import LocalAgent

final class AIAssistantOutbox {
    typealias File = AIAssistantRecord.ComposerFile

    private let history: AIAssistantHistory
    private(set) var active: String?

    init(history: AIAssistantHistory) {
        self.history = history
    }

    var first: AIAssistantRecord.Delivery? {
        history.records.compactMap(\.delivery).min { $0.order < $1.order }
    }

    var queued: [AIAssistantRecord] {
        history.records.filter { $0.delivery != nil }.sorted {
            ($0.delivery?.order ?? 0, $0.id) < ($1.delivery?.order ?? 0, $1.id)
        }
    }

    func nextNativeOffer(after predecessor: String) -> (record: AIAssistantRecord, after: String)? {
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

    func removable(_ ids: Set<Int32>) -> Set<Int32> {
        ids.subtracting(activeIds).filter { !changeNative($0, text: nil) }
    }

    func enqueue(_ items: [(text: String, file: File?)], typed: String?, plan: Bool, replyTo: Int32?, quote: AIAssistantRecord.Quote?, composerRevision: UUID? = nil) -> [AIAssistantRecord] {
        let token = UUID().uuidString.lowercased()
        let order = (history.records.compactMap { $0.delivery?.order }.max() ?? 0) + 1
        let records = items.enumerated().map { index, item in
            let delivery = AIAssistantRecord.Delivery(token: token, order: order, typed: typed, plan: plan, file: item.file)
            return history.append(outgoing: true, text: item.text, replyTo: index == 0 ? replyTo : nil, quote: index == 0 ? quote : nil, composerRevision: composerRevision, delivery: delivery)
        }
        history.flush()
        if history.persistent, history.hasUnsavedRecords {
            history.remove(ids: Set(records.map(\.id)))
            return []
        }
        return records
    }

    func begin(online: Bool, compacting: Bool, pending: Int) -> [AIAssistantRecord] {
        guard online, !compacting, pending == 0, active == nil, let head = first else { return [] }
        active = head.token
        let records = history.beginDelivery(head.token)
        if history.hasUnsavedRecords {
            release(head.token)
            return []
        }
        return records
    }

    func claim(_ token: String) -> Bool {
        guard active == nil, first?.token == token else { return false }
        active = token
        return true
    }

    func finish(_ token: String) {
        for record in history.records where record.delivery?.token == token {
            history.update(id: record.id) { $0.delivery = nil }
        }
        history.flush()
        release(token)
    }

    func release(_ token: String) {
        if active == token { active = nil }
    }

    private var activeIds: Set<Int32> {
        guard let active else { return [] }
        return Set(history.records.filter { $0.delivery?.token == active }.map(\.id))
    }

    func changeNative(_ id: Int32, text: String?) -> Bool {
        guard let record = history.records.first(where: { $0.id == id }), record.delivery?.native != nil else { return false }
        history.update(id: id) { $0.delivery?.native?.change = .init(text: text) }
        history.flush()
        return true
    }

    func resolveChange(_ id: Int32, change: AIAssistantRecord.Delivery.Change, applied: Bool) {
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

    func edit(_ id: Int32, text: String) -> Bool {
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
