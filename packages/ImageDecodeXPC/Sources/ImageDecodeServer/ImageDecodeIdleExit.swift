import Foundation

final class ImageDecodeIdleExit {
    final class Activity {
        private let lock = NSLock()
        private var owner: ImageDecodeIdleExit?

        init(owner: ImageDecodeIdleExit) { self.owner = owner }

        deinit { finish() }

        func finish() {
            lock.lock()
            let owner = self.owner
            self.owner = nil
            lock.unlock()
            owner?.endRequest()
        }
    }

    private let lock = NSLock()
    private let timeout: TimeInterval
    private let clock: () -> TimeInterval
    private let terminate: () -> Void
    private var visible: Set<UUID> = []
    private var activeRequests = 0
    private var lastActivity: TimeInterval
    private var terminated = false
    private var timer: DispatchSourceTimer?

    init(timeout: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, terminate: @escaping () -> Void) {
        self.timeout = timeout
        self.clock = clock
        self.terminate = terminate
        lastActivity = clock()
    }

    deinit { timer?.cancel() }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + min(1, timeout), repeating: min(1, timeout))
        timer.setEventHandler { [weak self] in self?.check() }
        self.timer = timer
        timer.resume()
    }

    func activity() {
        lock.lock()
        lastActivity = clock()
        lock.unlock()
    }

    func setVisible(_ value: Bool, owner: UUID) {
        lock.lock()
        if value { visible.insert(owner) } else { visible.remove(owner) }
        lastActivity = clock()
        lock.unlock()
    }

    func beginRequest() -> Activity {
        lock.lock()
        activeRequests += 1
        lastActivity = clock()
        lock.unlock()
        return Activity(owner: self)
    }

    private func endRequest() {
        lock.lock()
        activeRequests -= 1
        lastActivity = clock()
        lock.unlock()
    }

    func check() {
        lock.lock()
        let shouldTerminate = !terminated && activeRequests == 0 && visible.isEmpty && clock() - lastActivity >= timeout
        if shouldTerminate { terminated = true }
        lock.unlock()
        if shouldTerminate { terminate() }
    }
}
