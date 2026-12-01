import Foundation

private final class ImageDecodeMainRunLoopSource {
    private final class PendingTurn {
        let lock = NSLock()
        var action: (() -> Void)?

        func perform() {
            lock.lock()
            let action = self.action
            self.action = nil
            lock.unlock()
            action?()
        }
    }

    private let pending = PendingTurn()
    private let source: CFRunLoopSource

    init() {
        var context = CFRunLoopSourceContext(version: 0, info: Unmanaged.passUnretained(pending).toOpaque(), retain: { info in
            guard let info = info else { return nil }
            return UnsafeRawPointer(Unmanaged.passRetained(Unmanaged<PendingTurn>.fromOpaque(info).takeUnretainedValue()).toOpaque())
        }, release: { info in
            guard let info = info else { return }
            Unmanaged<PendingTurn>.fromOpaque(info).release()
        }, copyDescription: nil, equal: nil, hash: nil, schedule: nil, cancel: nil, perform: { info in
            guard let info = info else { return }
            Unmanaged<PendingTurn>.fromOpaque(info).takeUnretainedValue().perform()
        })
        source = CFRunLoopSourceCreate(nil, 0, &context)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func schedule(_ action: @escaping () -> Void) {
        pending.lock.lock()
        pending.action = action
        pending.lock.unlock()
        CFRunLoopSourceSignal(source)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    deinit {
        CFRunLoopSourceInvalidate(source)
    }
}

public final class ImageDecodeMainDelivery {
    public static let shared = ImageDecodeMainDelivery()

    private let lock = NSLock()
    private let scheduleTurn: (@escaping () -> Void) -> Void
    private let maximumTurnWork: TimeInterval
    private let maximumCallbacksPerTurn: Int
    private var pending: [() -> Void] = []
    private var scheduled = false

    public init(maximumTurnWork: TimeInterval = 0.001, maximumCallbacksPerTurn: Int = 8) {
        let source = ImageDecodeMainRunLoopSource()
        self.scheduleTurn = { source.schedule($0) }
        self.maximumTurnWork = max(0.0001, maximumTurnWork)
        self.maximumCallbacksPerTurn = max(1, maximumCallbacksPerTurn)
    }

    init(maximumTurnWork: TimeInterval, maximumCallbacksPerTurn: Int = 8, scheduleTurn: @escaping (@escaping () -> Void) -> Void) {
        self.scheduleTurn = scheduleTurn
        self.maximumTurnWork = max(0.0001, maximumTurnWork)
        self.maximumCallbacksPerTurn = max(1, maximumCallbacksPerTurn)
    }

    public func deliver(_ action: @escaping () -> Void) {
        if Thread.isMainThread {
            action()
        } else {
            enqueue(action)
        }
    }

    public func enqueue(_ action: @escaping () -> Void) {
        lock.lock()
        pending.append(action)
        let needsSchedule = !scheduled
        if needsSchedule { scheduled = true }
        lock.unlock()
        if needsSchedule {
            nextTurn()
        }
    }

    private func nextTurn() {
        scheduleTurn { [weak self] in
            self?.drain()
        }
    }

    private func drain() {
        let started = ProcessInfo.processInfo.systemUptime
        var callbacks = 0
        while true {
            lock.lock()
            let work = pending
            pending.removeAll(keepingCapacity: true)
            lock.unlock()
            var completed = 0
            for action in work {
                action()
                completed += 1
                callbacks += 1
                if callbacks >= maximumCallbacksPerTurn || ProcessInfo.processInfo.systemUptime - started >= maximumTurnWork { break }
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            lock.lock()
            if completed < work.count {
                pending.insert(contentsOf: work[completed...], at: 0)
            }
            let hasPending = !pending.isEmpty
            scheduled = hasPending
            lock.unlock()
            if !hasPending { return }
            if callbacks >= maximumCallbacksPerTurn || elapsed >= maximumTurnWork {
                nextTurn()
                return
            }
        }
    }
}
