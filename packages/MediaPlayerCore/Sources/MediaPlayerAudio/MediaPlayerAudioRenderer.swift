import Foundation
import PlatformServices
import TelegramRust

public func perceptualAudioGain(for volume: Float) -> Float {
    guard volume.isFinite else { return 0 }
    let level = min(max(volume, 0), 1)
    return level * level * level
}

private let rendererKey = DispatchSpecificKey<Void>()
private let rendererQueue: DispatchQueue = {
    let queue = DispatchQueue(label: "org.telegram.MediaPlayer.audio-renderer")
    queue.setSpecific(key: rendererKey, value: ())
    return queue
}()

private final class FrameReader {
    let queue: DispatchQueue
    let take: () -> PCMAudioResult

    init(_ queue: DispatchQueue, _ take: @escaping () -> PCMAudioResult) {
        self.queue = queue
        self.take = take
    }
}

private final class AudioPlayerRendererContext {
    let source: AudioPlayerRendererBufferContext
    let tap: (any MediaPlayerAudioTap)?
    var reader: FrameReader?
    private let audio: PlatformAudio
    private let format = PlatformPCMFormat(sampleRate: PCMAudioChunk.sampleRate, channels: PCMAudioChunk.channels)
    private(set) var output: PlatformPCMOutput?
    private var idle: DispatchWorkItem?
    private var silence: SilentPlayback?
    private var attempt: OutputAttempt?

    init(_ source: AudioPlayerRendererBufferContext, _ audio: PlatformAudio, _ tap: (any MediaPlayerAudioTap)?) {
        self.source = source
        self.audio = audio
        self.tap = tap
        source.notifyLowWater = { [weak self] in
            rendererQueue.async { [weak self] in self?.checkBuffer() }
        }
    }

    deinit { close() }

    private func close() {
        cancelIdle()
        output?.close()
        output = nil
    }

    private func cancelIdle() {
        idle?.cancel()
        idle = nil
    }

    func start() {
        let order = source.step(TelegramPCMEventStart)
        if order.action == TelegramPCMActionOpen {
            open(order)
            setRate(0)
        }
    }

    func stop() {
        if source.step(TelegramPCMEventStop, yes: output != nil).action == TelegramPCMActionClose {
            silence = nil
            attempt = nil
            close()
        }
    }

    func setBaseRate(_ rate: Double) {
        guard source.step(TelegramPCMEventSpeed, value: rate).action == TelegramPCMActionSpeed else { return }
        output?.setSpeed(rate)
        source.step(TelegramPCMEventRetimed, value: rate)
    }

    func setRate(_ rate: Double) {
        if rate.isZero {
            let order = source.step(TelegramPCMEventPause, yes: output != nil)
            if idle == nil, order.action == TelegramPCMActionSchedule {
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.idle = nil
                    if self.source.step(TelegramPCMEventIdle).action == TelegramPCMActionStop { self.output?.stop() }
                }
                idle = item
                rendererQueue.asyncAfter(deadline: .now() + order.delay, execute: item)
            }
        } else {
            cancelIdle()
            let order = source.step(TelegramPCMEventPlay, yes: output != nil, also: silence != nil)
            if order.action == TelegramPCMActionOpen {
                open(order)
            } else if order.action == TelegramPCMActionRestart, let output {
                let started = output.start()
                source.step(TelegramPCMEventRestarted, yes: started)
                if !started {
                    close()
                    open(order)
                }
            }
            source.step(TelegramPCMEventRunning)
        }
        updateSilence()
    }

    func setVolume(_ volume: Float) {
        source.step(TelegramPCMEventVolume, value: Double(volume))
        output?.setVolume(perceptualAudioGain(for: volume))
    }

    func outputChanged() {
        let stopped = output?.isRunning == false
        let order = source.step(TelegramPCMEventChanged, value: stopped ? PlatformClock.now : 0, yes: silence != nil, also: stopped)
        switch order.action {
        case TelegramPCMActionMissed:
            attempt?.missedChange = true
        case TelegramPCMActionWait, TelegramPCMActionReplace:
            close()
            let next = source.step(TelegramPCMEventLost, yes: order.action == TelegramPCMActionWait)
            if next.action == TelegramPCMActionOpen { open(next) }
            updateSilence()
        default:
            break
        }
    }

    private func open(_ order: TelegramPCMOrder) {
        guard SilentPlayback.count == 0 else { return tryOutput(order) }
        output = audio.makeOutput(format, speed: order.rate, gain: perceptualAudioGain(for: Float(order.volume)), source: source)
        let started = output?.start() == true
        if !started { close() }
        source.step(TelegramPCMEventOpened, value: PlatformClock.now, yes: started)
    }

    private func tryOutput(_ order: TelegramPCMOrder) {
        guard attempt == nil else { return }
        let attempt = OutputAttempt()
        self.attempt = attempt
        DispatchQueue.global().async { [weak self, audio, format] in
            let output = audio.makeOutput(format, speed: order.rate, gain: perceptualAudioGain(for: Float(order.volume)), source: attempt)
            let started = output?.start() == true
            if !started { output?.close() }
            rendererQueue.async { [weak self] in
                guard let self, self.attempt === attempt else {
                    if started { DispatchQueue.global().async { output?.close() } }
                    return
                }
                self.attempt = nil
                let current = self.source.step(TelegramPCMEventOpened, value: PlatformClock.now, yes: started)
                if started, let output {
                    self.output = output
                    output.setSpeed(current.rate)
                    output.setVolume(perceptualAudioGain(for: Float(current.volume)))
                    attempt.play(self.source)
                    self.updateSilence()
                }
                if attempt.missedChange { self.outputChanged() }
            }
        }
    }

    private func updateSilence() {
        let order = source.step(TelegramPCMEventSilence, yes: output != nil)
        guard order.action == TelegramPCMActionSilence else {
            silence = nil
            attempt = nil
            return
        }
        guard silence == nil else { return }
        silence = SilentPlayback(queue: rendererQueue, interval: order.delay) { [weak self] in
            guard let self else { return }
            if self.attempt == nil {
                let retry = self.source.step(TelegramPCMEventRetry, value: PlatformClock.now)
                if retry.action == TelegramPCMActionTry { self.tryOutput(retry) }
            }
            var empty: [UInt8] = []
            _ = self.source.render(into: &empty, count: 0)
            self.source.step(TelegramPCMEventSilent)
        }
    }

    func checkBuffer() {
        while true {
            let order = source.step(TelegramPCMEventRequest)
            if order.action == TelegramPCMActionCopy { continue }
            guard order.action == TelegramPCMActionRead, let reader else { return }
            reader.queue.async { [weak self, weak reader] in
                guard let reader else { return }
                let frame = reader.take()
                rendererQueue.async { [weak self] in
                    guard let self, self.reader === reader else { return }
                    self.accept(frame)
                }
            }
            return
        }
    }

    private func accept(_ result: PCMAudioResult) {
        switch result {
        case let .frame(chunk):
            source.prime(tap)
            let bytes = chunk.samples
            let order = source.step(TelegramPCMEventSamples, yes: chunk.sampleIndex != nil, also: tap?.tapIsActive == true,
                                    sample: chunk.sampleIndex ?? 0, bytes: bytes)
            if order.action == TelegramPCMActionRestartTap || order.action == TelegramPCMActionFeed {
                tap?.feedAudioTap(Data(bytes.prefix(order.count)), sampleIndex: order.sample, restart: order.action == TelegramPCMActionRestartTap)
                if bytes.count > order.count { tap?.feedAudioTap(Data(bytes.dropFirst(order.count)), sampleIndex: order.end, restart: false) }
            }
            source.step(TelegramPCMEventEnqueue, sample: order.sample, bytes: bytes)
        case .skipFrame:
            source.step(TelegramPCMEventSkip)
        case .noFrames, .finished:
            reader = nil
            if case .finished = result { source.step(TelegramPCMEventFinished) } else { source.step(TelegramPCMEventEnd) }
            return
        }
        rendererQueue.async { [weak self] in self?.checkBuffer() }
    }
}

public final class MediaPlayerAudioRenderer {
    private var context: AudioPlayerRendererContext?
    private var observer: NSObjectProtocol?
    public let clock: PlatformMediaClock

    public init(baseRate: Double, volume: Float, audioFeatureTap: (any MediaPlayerAudioTap)? = nil, audio: PlatformAudio = Platform.current.audio, updatedRate: @escaping () -> Void) {
        if DispatchQueue.getSpecific(key: rendererKey) == nil { rendererQueue.sync {} }
        let clock = audio.makeOutputClock()
        self.clock = clock
        clock.setRate(baseRate)
        rendererQueue.async {
            let source = AudioPlayerRendererBufferContext(clock: clock, rate: baseRate, volume: volume, updatedRate: updatedRate)
            self.context = AudioPlayerRendererContext(source, audio, audioFeatureTap)
        }
        AudioListener.retainOutputListener()
        observer = NotificationCenter.default.addObserver(forName: AudioNotification.audioOutputDeviceDidChange.notificationName, object: nil, queue: nil) { [weak self] _ in
            rendererQueue.async { [weak self] in self?.context?.outputChanged() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        AudioListener.releaseOutputListener()
        let handoff = QueueHandoff(context)
        context = nil
        rendererQueue.async { _ = handoff.take() }
    }

    private func withContext(_ action: @escaping (AudioPlayerRendererContext) -> Void) {
        rendererQueue.async { if let context = self.context { action(context) } }
    }

    public func start() { withContext { $0.start() } }
    public func stop() { withContext { $0.stop() } }
    public func setVolume(_ volume: Float) { withContext { $0.setVolume(volume) } }
    public func setRate(_ rate: Double) { withContext { $0.setRate(rate) } }
    public func setBaseRate(_ baseRate: Double) { withContext { $0.setBaseRate(baseRate) } }

    public func isOutputRunning(_ completion: @escaping (Bool) -> Void) {
        withContext { completion($0.output?.isRunning == true) }
    }

    public func primeAudioFeatures() {
        rendererQueue.async { [weak self] in
            if let context = self?.context { context.source.prime(context.tap) }
        }
    }

    public func beginRequestingFrames(queue: DispatchQueue, takeFrame: @escaping () -> PCMAudioResult) {
        withContext { context in
            guard context.reader == nil else { return }
            context.reader = FrameReader(queue, takeFrame)
            context.source.step(TelegramPCMEventBegin)
            context.checkBuffer()
        }
    }

    public func endRequestingFrames() {
        withContext { context in
            context.reader = nil
            context.source.step(TelegramPCMEventEnd)
        }
    }

    public func flushBuffers(at timestamp: Double, completion: @escaping () -> Void) {
        withContext { context in
            func reset() { context.source.step(TelegramPCMEventFlush, value: timestamp) }
            if let output = context.output { output.reset(reset) } else { reset() }
            completion()
        }
    }
}
