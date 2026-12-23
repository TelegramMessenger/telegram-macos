import Foundation
import WidgetEngineContract

package final class WidgetCallbackOutbox {
    private let condition: WidgetHelperCondition
    private var records: [Data] = []
    private var bytes = 0
    private var sent = 0
    private var isClosed = false { didSet { if isClosed { question?.signal() } } }
    private var lastQuery = 0
    private var question: DispatchSemaphore?
    private var answer: String?

    init(_ condition: WidgetHelperCondition) { self.condition = condition }

    package func emit(_ callback: WidgetEngineCallback) {
        let callback = callback.admitted, record = callback.record
        condition.withLock {
            append(record)
            if case .died = callback { isClosed = true }
        }
    }

    package func query(_ json: String) -> String {
        let answered = DispatchSemaphore(value: 0)
        let isAsked = condition.withLock { () -> Bool in
            let record = WidgetEngineCallback.query(id: lastQuery + 1, json).record
            guard WidgetEngineCallback(record) != nil else { return false }
            lastQuery += 1
            (question, answer) = (answered, nil)
            append(record)
            if isClosed { answered.signal() }
            return true
        }
        guard isAsked else { return "{\"error\":\"invalid query\"}" }
        answered.wait()
        return condition.withLock { answer } ?? "{\"error\":\"dead\"}"
    }

    func answer(_ query: Int, _ json: String) {
        condition.withLock {
            guard query == lastQuery else { return }
            answer = json
            question?.signal()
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
