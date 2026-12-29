import Foundation

final class PortableCameraFeed {
    enum Event {
        case frame(PlatformVideoFrame, at: Int64)
        case sound([UInt8], at: Int64)
        case silent
        case ended(run: Int)
    }

    private let devices: PlatformCaptureDevices
    private let now: () -> Int64
    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var receive: ((Event) -> Void)?
    private var hearsSound = false
    private var wantsSound = false
    private var microphone: PlatformMicrophone?
    private var microphoneAttempt: UInt64 = 0
    private var waiting: (frame: PlatformVideoFrame, time: Int64)?
    private var state = (hasCamera: false, isRunning: false, run: 0)

    init(devices: PlatformCaptureDevices, now: @escaping () -> Int64) { (self.devices, self.now) = (devices, now) }

    var hasCamera: Bool {
        get { lock.withLock { state.hasCamera } }
        set { lock.withLock { state.hasCamera = newValue } }
    }

    var isRunning: Bool { lock.withLock { state.isRunning } }
    var run: Int { lock.withLock { state.run } }
    var soundRate: Int? { lock.withLock { microphone?.sampleRate } }

    func connect(on queue: DispatchQueue, hearsSound: Bool, receive: @escaping (Event) -> Void) {
        lock.withLock { (self.queue, self.hearsSound, self.receive) = (queue, hearsSound, receive) }
    }

    func start() {
        lock.withLock { (state.isRunning, state.run) = (true, state.run + 1) }
        openMicrophone()
    }

    func stop() {
        let (open, run): (PlatformMicrophone?, Int?) = lock.withLock {
            defer { (microphone, waiting, state.isRunning, microphoneAttempt) = (nil, nil, false, microphoneAttempt &+ 1) }
            return (microphone, state.isRunning ? state.run : nil)
        }
        open?.stop()
        if let run { send { .ended(run: run) } }
    }

    func addSound() {
        lock.withLock { wantsSound = true }
        openMicrophone()
    }

    func show(_ frame: PlatformVideoFrame) {
        let time = now()
        let isFirst: Bool = lock.withLock {
            guard state.isRunning, receive != nil else { return false }
            defer { waiting = (frame, time) }
            return waiting == nil
        }
        guard isFirst else { return }
        send { [self] in
            lock.withLock {
                defer { waiting = nil }
                return waiting.map { .frame($0.frame, at: $0.time) }
            }
        }
    }

    private func send(_ event: @escaping () -> Event?) {
        guard let (queue, receive) = lock.withLock({ queue.flatMap { queue in receive.map { (queue, $0) } } }) else { return }
        queue.async { event().map(receive) }
    }

    private func openMicrophone() {
        guard let (queue, attempt): (DispatchQueue, UInt64) = lock.withLock({
            guard state.isRunning, hearsSound, wantsSound, microphone == nil, let queue = self.queue else { return nil }
            microphoneAttempt &+= 1
            return (queue, microphoneAttempt)
        }) else { return }
        let opened = try? devices.startMicrophone(uniqueID: nil, on: queue) { [weak self] event in
            guard let self, event != .routeChanged else { return }
            let receive: ((Event) -> Void)? = self.lock.withLock {
                guard self.microphoneAttempt == attempt else { return nil }
                if event == .lost { (self.microphone, self.microphoneAttempt) = (nil, self.microphoneAttempt &+ 1) }
                return self.receive
            }
            guard let receive else { return }
            if case let .sound(bytes) = event { receive(.sound(bytes, at: self.now())) } else { receive(.silent) }
        }
        let isNeeded: Bool = lock.withLock {
            guard state.isRunning, microphone == nil, microphoneAttempt == attempt else { return false }
            microphone = opened
            return true
        }
        if !isNeeded { opened?.stop() }
    }
}
