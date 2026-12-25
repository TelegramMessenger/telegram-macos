import Foundation
#if canImport(CoreGraphics)
import MacPixels
#endif

public final class ImageDecodeMainDelivery {
    public static let shared = ImageDecodeMainDelivery()

    private let lock = NSLock()
    private let scheduleTurn: (@escaping () -> Void) -> Void
    private let maximumTurnWork: TimeInterval
    private let maximumCallbacksPerTurn: Int
    private var pending: [() -> Void] = []
    private var pendingHead = 0
    private var scheduled = false

    public init(maximumTurnWork: TimeInterval = 0.001, maximumCallbacksPerTurn: Int = 8) {
        #if canImport(CoreGraphics)
        let source = MainRunLoopSource()
        self.scheduleTurn = { source.schedule($0) }
        #else
        self.scheduleTurn = { DispatchQueue.main.async(execute: $0) }
        #endif
        self.maximumTurnWork = max(0.0001, maximumTurnWork)
        self.maximumCallbacksPerTurn = max(1, maximumCallbacksPerTurn)
    }

    init(maximumTurnWork: TimeInterval, maximumCallbacksPerTurn: Int = 8, scheduleTurn: @escaping (@escaping () -> Void) -> Void) {
        self.scheduleTurn = scheduleTurn
        self.maximumTurnWork = max(0.0001, maximumTurnWork)
        self.maximumCallbacksPerTurn = max(1, maximumCallbacksPerTurn)
    }

    public func deliver(_ action: @escaping () -> Void) {
        submit(action, immediately: Thread.isMainThread)
    }

    public func enqueue(_ action: @escaping () -> Void) {
        submit(action, immediately: false)
    }

    private func submit(_ action: @escaping () -> Void, immediately: Bool) {
        lock.lock()
        if immediately && pendingHead >= pending.count {
            lock.unlock()
            return action()
        }
        pending.append(action)
        let needsSchedule = !scheduled
        scheduled = true
        lock.unlock()
        if needsSchedule { nextTurn() }
    }

    private func nextTurn() {
        scheduleTurn { [weak self] in self?.drain() }
    }

    private func drain() {
        let started = ProcessInfo.processInfo.systemUptime
        var callbacks = 0
        while true {
            lock.lock()
            guard pendingHead < pending.count else {
                pendingHead = 0
                pending.removeAll(keepingCapacity: pending.capacity <= 64)
                scheduled = false
                lock.unlock()
                return
            }
            if callbacks >= maximumCallbacksPerTurn || (callbacks > 0 && ProcessInfo.processInfo.systemUptime - started >= maximumTurnWork) {
                if pendingHead > 64 && pendingHead * 2 >= pending.count {
                    pending.removeFirst(pendingHead)
                    pendingHead = 0
                }
                lock.unlock()
                nextTurn()
                return
            }
            let action = pending[pendingHead]
            pending[pendingHead] = {}
            pendingHead += 1
            if pendingHead == pending.count {
                pendingHead = 0
                pending.removeAll(keepingCapacity: pending.capacity <= 64)
            }
            lock.unlock()
            action()
            callbacks += 1
        }
    }
}
