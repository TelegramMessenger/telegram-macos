import Foundation

final class IdleReleaseHolder<State: AnyObject> {
    private let lock = NSLock()
    private let idleTimeout: TimeInterval
    private let clock: () -> TimeInterval
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private let load: () -> State
    private let release: (State) -> Void
    private let canRelease: () -> Bool
    private var state: State?
    private var users = 0
    private var idleSince: TimeInterval?
    private var isCheckPending = false
    private var isClosedValue = false

    init(idleTimeout: TimeInterval,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, action in
             DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: action)
         },
         canRelease: @escaping () -> Bool = { true },
         load: @escaping () -> State,
         release: @escaping (State) -> Void) {
        self.idleTimeout = idleTimeout
        self.clock = clock
        self.schedule = schedule
        self.canRelease = canRelease
        self.load = load
        self.release = release
    }

    var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isClosedValue
    }

    var isLoaded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state != nil
    }

    var userCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return users
    }

    func acquire() -> State? {
        lock.lock()
        defer { lock.unlock() }
        if isClosedValue {
            return nil
        }
        users += 1
        idleSince = nil
        if let state = state {
            return state
        }
        let state = load()
        self.state = state
        return state
    }

    func relinquish() {
        lock.lock()
        users = max(0, users - 1)
        var shouldSchedule = false
        if users == 0, state != nil, !isClosedValue {
            idleSince = clock()
            if !isCheckPending {
                isCheckPending = true
                shouldSchedule = true
            }
        }
        lock.unlock()
        if shouldSchedule {
            scheduleCheck(after: idleTimeout)
        }
    }

    func restartIdleWindow() {
        lock.lock()
        if users == 0, idleSince != nil {
            idleSince = clock()
        }
        lock.unlock()
    }

    func touch() {
        if acquire() != nil {
            relinquish()
        }
    }

    func close() -> State? {
        lock.lock()
        defer { lock.unlock() }
        isClosedValue = true
        idleSince = nil
        let state = self.state
        self.state = nil
        return state
    }

    private func scheduleCheck(after delay: TimeInterval) {
        schedule(delay) { [weak self] in
            self?.check()
        }
    }

    private func check() {
        lock.lock()
        isCheckPending = false
        var released: State?
        var nextDelay: TimeInterval?
        if users == 0, !isClosedValue, state != nil, let idleSince = idleSince {
            let elapsed = clock() - idleSince
            if elapsed >= idleTimeout, canRelease() {
                released = state
                state = nil
                self.idleSince = nil
            } else if elapsed >= idleTimeout {
                self.idleSince = clock()
                isCheckPending = true
                nextDelay = idleTimeout
            } else {
                isCheckPending = true
                nextDelay = idleTimeout - elapsed
            }
        }
        lock.unlock()
        if let released = released {
            release(released)
        }
        if let nextDelay = nextDelay {
            scheduleCheck(after: nextDelay)
        }
    }
}
