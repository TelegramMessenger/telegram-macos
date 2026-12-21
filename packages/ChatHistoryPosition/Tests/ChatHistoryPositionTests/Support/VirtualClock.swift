import Foundation
import ChatHistoryPosition

final class VirtualClock {
    static let frame = 1.0 / 120

    private(set) var now: PositionTime
    private var pending: [(request: TimerRequest, fire: (TimerRequest) -> Void)] = []

    init(start: PositionTime = PositionTime(seconds: 1000)) { now = start }

    func schedule(_ request: TimerRequest, _ fire: @escaping (TimerRequest) -> Void) {
        cancel(request.kind)
        let index = pending.firstIndex { request.at < $0.request.at } ?? pending.endIndex
        pending.insert((request, fire), at: index)
    }

    func cancel(_ kind: TimerKind) {
        if let index = pending.firstIndex(where: { $0.request.kind == kind }) { pending.remove(at: index) }
    }

    func advance(to time: PositionTime) {
        while let entry = pending.first, entry.request.at <= time {
            pending.removeFirst()
            now = max(now, entry.request.at)
            entry.fire(entry.request)
        }
        now = max(now, time)
    }

    func advanceFrame() { advance(to: now.adding(VirtualClock.frame)) }
}
