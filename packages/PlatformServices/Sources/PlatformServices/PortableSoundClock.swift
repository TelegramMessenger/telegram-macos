import Foundation

public final class PortableSoundClock {
    public let clock: PortableMediaClock
    public var onMove: (() -> Void)?
    private let now: () -> Double
    private let output: PortableSoundOutput
    private let lock = NSLock()
    private var sound: PortableSoundQueue?
    private var observation: PlatformObservation?
    private var isClosed = false

    public init(audio: PlatformAudio, queue: DispatchQueue = DispatchQueue(label: "media.sound-clock", qos: .userInteractive),
                interval: Double? = 0.02, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        let clock = PortableMediaClock(now: now)
        (self.clock, self.now) = (clock, now)
        output = PortableSoundOutput(audio: audio, clock: clock, queue: queue, interval: interval, now: now)
        observation = audio.observeDefaultOutput { [weak output] in output?.reopen() }
    }

    deinit {
        shutdown()
    }

    public var rate: Float { Float(clock.requestedRate) }
    public var seconds: Double { clock.seconds }

    public func setRate(_ rate: Float, atSeconds seconds: Double?) {
        guard rate.isFinite else { return }
        let changed: Bool = lock.withLock {
            guard !isClosed else { return false }
            let wanted = max(0, Double(rate)), before = clock.requestedRate
            _ = clock.change(rate: wanted, at: seconds)
            if seconds != nil { sound?.forget() }
            if wanted == 0 {
                sound?.pause()
            } else if before == 0 || seconds != nil {
                sound?.hold()
            } else if before != wanted {
                sound?.measureAgain()
            }
            return true
        }
        guard changed else { return }
        output.update()
        onMove?()
    }

    public func addSound(_ format: PlatformPCMFormat, muted: Bool, volume: Float,
                         onRoom: ((PortableSoundQueue) -> Void)? = nil) -> PortableSoundQueue? {
        let sound = PortableSoundQueue(format, clock: clock, muted: muted, volume: volume, now: now, onRoom: onRoom)
        sound.onGain = { [weak output] in output?.update() }
        sound.onFlush = { [weak output] in output?.reset() }
        sound.onClock = { [weak self] in self?.onMove?() }
        let (closed, previous) = lock.withLock {
            let previous = self.sound
            if !isClosed { self.sound = sound }
            return (isClosed, previous)
        }
        guard !closed else { return nil }
        previous?.close()
        if clock.requestedRate > 0 { sound.hold() }
        output.play(sound)
        return sound
    }

    public func removeSound(_ removed: PortableSoundQueue) {
        let found = lock.withLock {
            guard sound === removed else { return false }
            sound = nil
            return true
        }
        guard found else { return }
        removed.close()
        clock.release()
        output.play(nil)
        onMove?()
    }

    public func tick() {
        output.tick()
    }

    public func shutdown() {
        let taken: (sound: PortableSoundQueue?, observation: PlatformObservation?)? = lock.withLock {
            guard !isClosed else { return nil }
            isClosed = true
            defer { (sound, observation) = (nil, nil) }
            return (sound, observation)
        }
        guard let taken else { return }
        taken.observation?.cancel()
        _ = clock.change(rate: 0, at: nil)
        taken.sound?.close()
        output.close()
    }
}

final class PortableSoundOutput {
    private static let retryDelay = 1.0

    private let queue: DispatchQueue
    private let audio: PlatformAudio
    private let clock: PortableMediaClock
    private let now: () -> Double
    private let interval: Double?
    private var sound: PortableSoundQueue?
    private var output: PlatformPCMOutput?
    private var isRunning = false
    private var rate = 1.0
    private var gain: Float = 1
    private var retryAt = 0.0
    private var timer: DispatchSourceTimer?

    init(audio: PlatformAudio, clock: PortableMediaClock, queue: DispatchQueue, interval: Double?, now: @escaping () -> Double) {
        (self.audio, self.clock, self.queue, self.interval, self.now) = (audio, clock, queue, interval, now)
    }

    deinit {
        timer?.cancel()
        output?.close()
    }

    func play(_ sound: PortableSoundQueue?) {
        queue.async { [self] in
            if sound !== self.sound { discard() }
            self.sound = sound
            retryAt = 0
            apply()
        }
    }

    func update() {
        queue.async { [self] in
            retryAt = 0
            apply()
        }
    }

    func reset() {
        queue.async { [self] in output?.reset {} }
    }

    func reopen() {
        queue.async { [self] in
            discard()
            retryAt = 0
            sound?.forget()
            if clock.requestedRate > 0 { sound?.hold() }
            apply()
        }
    }

    func close() {
        queue.async { [self] in
            discard()
            sound = nil
            run(false)
        }
    }

    func tick() {
        queue.async { [self] in step() }
    }

    private func step() {
        if isRunning, output?.isRunning != true {
            discard()
            retryAt = now() + Self.retryDelay
            sound?.playSilently()
        } else if output == nil, clock.requestedRate > 0, now() >= retryAt {
            apply()
        }
        sound?.tick()
    }

    private func apply() {
        guard let sound else {
            run(false)
            return
        }
        let wanted = clock.requestedRate
        guard wanted > 0 else {
            if isRunning { output?.stop() }
            isRunning = false
            run(false)
            return
        }
        run(true)
        if output == nil, now() >= retryAt {
            (rate, gain) = (wanted, sound.gain)
            output = audio.makeOutput(sound.format, speed: rate, gain: gain, source: sound)
            if output == nil { retryAt = now() + Self.retryDelay }
        }
        if let output {
            if rate != wanted {
                rate = wanted
                output.setSpeed(wanted)
            }
            if gain != sound.gain {
                gain = sound.gain
                output.setVolume(gain)
            }
            if !isRunning {
                isRunning = output.start()
                if !isRunning {
                    discard()
                    retryAt = now() + Self.retryDelay
                }
            }
        }
        if !isRunning { sound.playSilently() }
    }

    private func discard() {
        output?.close()
        output = nil
        isRunning = false
    }

    private func run(_ active: Bool) {
        guard active else {
            timer?.cancel()
            timer = nil
            return
        }
        guard timer == nil, let interval else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.step() }
        self.timer = timer
        timer.resume()
    }
}
