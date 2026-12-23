import Foundation
import WidgetEngineContract

package final class WidgetCallbackOutbox {
    private let condition: NSCondition
    private var records: [Data] = []
    private var bytes = 0
    private var sent = 0
    private var isClosed = false
    private var lastQuery = 0
    private var answer: String?

    init(_ condition: NSCondition) { self.condition = condition }

    package func emit(_ callback: WidgetEngineCallback) {
        let callback = callback.admitted, record = callback.record
        condition.withLock {
            append(record)
            if case .died = callback { isClosed = true }
        }
    }

    package func query(_ json: String) -> String {
        condition.withLock {
            let record = WidgetEngineCallback.query(id: lastQuery + 1, json).record
            guard WidgetEngineCallback(record) != nil else { return "{\"error\":\"invalid query\"}" }
            lastQuery += 1
            answer = nil
            append(record)
            while answer == nil, !isClosed { condition.wait() }
            return answer ?? "{\"error\":\"dead\"}"
        }
    }

    func answer(_ query: Int, _ json: String) {
        condition.withLock {
            guard query == lastQuery else { return }
            answer = json
            condition.broadcast()
        }
    }

    func close() {
        condition.withLock {
            isClosed = true
            condition.broadcast()
        }
    }

    func take(_ room: inout Int) -> (first: Int, records: [Data])? {
        let taken = Array(records.prefix {
            guard $0.count + 4 <= room else { return false }
            room -= $0.count + 4
            return true
        })
        guard !taken.isEmpty else { return nil }
        records.removeFirst(taken.count)
        bytes -= taken.reduce(0) { $0 + $1.count }
        defer { sent += taken.count }
        return (sent + 1, taken)
    }

    private func append(_ record: Data) {
        guard !isClosed else { return }
        isClosed = records.count + 1 >= WidgetEngineLimits.pendingCallbacks || record.count > WidgetEngineLimits.callbacks - bytes
        records.append(isClosed ? WidgetEngineCallback.died("the widget engine callback budget was exceeded").record : record)
        bytes += records.last?.count ?? 0
        condition.broadcast()
    }
}
