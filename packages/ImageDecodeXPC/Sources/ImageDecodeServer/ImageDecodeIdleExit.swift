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
    private var timerArmed = false
    private var timerFires = 0

    var timerFireCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return timerFires
    }

    init(timeout: TimeInterval, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, terminate: @escaping () -> Void) {
        self.timeout = timeout
        self.clock = clock
        self.terminate = terminate
        lastActivity = clock()
    }

    deinit { timer?.cancel() }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "org.telegram.ImageDecode.idleExit", qos: .utility))
        timer.schedule(deadline: .distantFuture)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.timerFires += 1
            self.lock.unlock()
            self.check()
        }
        self.timer = timer
        timer.resume()
        rescheduleLocked()
    }

    private func rescheduleLocked() {
        guard let timer else { return }
        guard !terminated && activeRequests == 0 && visible.isEmpty else {
            if timerArmed {
                timerArmed = false
                timer.schedule(deadline: .distantFuture)
            }
            return
        }
        timerArmed = true
        let remaining = max(0, lastActivity + timeout - clock())
        let leewayMs = min(50, max(5, Int(timeout * 250)))
        timer.schedule(deadline: .now() + remaining, leeway: .milliseconds(leewayMs))
    }

    func activity() {
        lock.lock()
        lastActivity = clock()
        rescheduleLocked()
        lock.unlock()
    }

    func setVisible(_ value: Bool, owner: UUID) {
        lock.lock()
        if value { visible.insert(owner) } else { visible.remove(owner) }
        lastActivity = clock()
        rescheduleLocked()
        lock.unlock()
    }

    func beginRequest() -> Activity {
        lock.lock()
        activeRequests += 1
        lastActivity = clock()
        rescheduleLocked()
        lock.unlock()
        return Activity(owner: self)
    }

    private func endRequest() {
        lock.lock()
        activeRequests -= 1
        lastActivity = clock()
        rescheduleLocked()
        lock.unlock()
    }

    func check() {
        lock.lock()
        let shouldTerminate = !terminated && activeRequests == 0 && visible.isEmpty && clock() - lastActivity >= timeout
        if shouldTerminate { terminated = true }
        rescheduleLocked()
        lock.unlock()
        if shouldTerminate { terminate() }
    }
}
