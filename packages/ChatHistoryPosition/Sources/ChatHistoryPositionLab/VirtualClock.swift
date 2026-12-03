import Foundation
import ChatHistoryPosition

public final class VirtualClock: PositionClock {
    public static let frame = 1.0 / 120

    public private(set) var now: PositionTime
    private var heap: [Entry] = []
    private var live: [TimerKind: UInt64] = [:]
    private var handlers: [UInt64: (TimerRequest) -> Void] = [:]
    private var serial: UInt64 = 0

    private struct Entry {
        var request: TimerRequest
        var serial: UInt64

        func precedes(_ other: Entry) -> Bool {
            if request.at != other.request.at { return request.at < other.request.at }
            return serial < other.serial
        }
    }

    public init(start: PositionTime = PositionTime(seconds: 1000)) {
        now = start
    }

    public var pendingCount: Int { live.count }

    public func nextFireTime() -> PositionTime? {
        dropStaleTop()
        return heap.first?.request.at
    }

    public func schedule(_ request: TimerRequest, _ fire: @escaping (TimerRequest) -> Void) {
        serial += 1
        if let previous = live[request.kind] {
            handlers[previous] = nil
        }
        live[request.kind] = serial
        handlers[serial] = fire
        push(Entry(request: request, serial: serial))
    }

    public func cancel(_ kind: TimerKind) {
        guard let current = live.removeValue(forKey: kind) else { return }
        handlers[current] = nil
    }

    public func advance(to time: PositionTime) {
        while true {
            dropStaleTop()
            guard let top = heap.first, top.request.at <= time else { break }
            popTop()
            live[top.request.kind] = nil
            guard let fire = handlers.removeValue(forKey: top.serial) else { continue }
            if now < top.request.at {
                now = top.request.at
            }
            fire(top.request)
        }
        if now < time {
            now = time
        }
    }

    public func advance(by interval: Double) {
        advance(to: now.adding(interval))
    }

    public func advanceFrame() {
        advance(by: VirtualClock.frame)
    }

    private func dropStaleTop() {
        while let top = heap.first, live[top.request.kind] != top.serial {
            popTop()
        }
    }

    private func push(_ entry: Entry) {
        heap.append(entry)
        var child = heap.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard heap[child].precedes(heap[parent]) else { break }
            heap.swapAt(child, parent)
            child = parent
        }
    }

    private func popTop() {
        guard !heap.isEmpty else { return }
        let last = heap.removeLast()
        guard !heap.isEmpty else { return }
        heap[0] = last
        var parent = 0
        while true {
            let left = 2 * parent + 1
            let right = left + 1
            var first = parent
            if left < heap.count, heap[left].precedes(heap[first]) { first = left }
            if right < heap.count, heap[right].precedes(heap[first]) { first = right }
            guard first != parent else { break }
            heap.swapAt(parent, first)
            parent = first
        }
    }
}
