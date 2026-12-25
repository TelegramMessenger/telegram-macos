import Foundation
import PlatformServices

public func perceptualAudioGain(for volume: Float) -> Float {
    guard volume.isFinite else { return 0 }
    let level = min(max(volume, 0), 1)
    return level * level * level
}

private let audioPlayerRendererQueue = SerialAudioQueue(label: "org.telegram.MediaPlayer.audio-renderer")

private final class RequestingFramesContext {
    let queue: DispatchQueue
    let takeFrame: () -> PCMAudioResult
    var isReading = false

    init(queue: DispatchQueue, takeFrame: @escaping () -> PCMAudioResult) {
        self.queue = queue
        self.takeFrame = takeFrame
    }
}

private final class AudioPlayerRendererContext {
    private let format = PlatformPCMFormat(sampleRate: PCMAudioChunk.sampleRate, channels: PCMAudioChunk.channels)
    private let audio: PlatformAudio
    let audioFeatureTap: (any MediaPlayerAudioTap)?
    private var primedAudioFeaturesActivation = -1
    private var restartAudioFeatures = true
    let bufferSizeInSeconds: Int = 5
    let lowWaterSizeInSeconds: Int = 2
    
    let updatedRate: () -> Void
    
    var paused = true
    var baseRate: Double
    var volume: Float
    
    private var output: PlatformPCMOutput?
    var isOutputStarted: Bool = false
    var idleStopTimer: DispatchWorkItem?
    static let idleStopDelay: Double = 3.0
    private var silence: SilentPlayback?
    private var attempt: OutputAttempt?
    private var retry = OutputRetry()
    
    let bufferContext: AudioPlayerRendererBufferContext
    
    var requestingFramesContext: RequestingFramesContext?
    
    init(clock: PlatformMediaClock, audio: PlatformAudio, baseRate: Double, volume: Float, audioFeatureTap: (any MediaPlayerAudioTap)?, updatedRate: @escaping () -> Void) {
        assert(audioPlayerRendererQueue.isCurrent)
        
        self.audio = audio
        self.baseRate = baseRate
        
        self.updatedRate = updatedRate
        self.volume = volume
        
        self.audioFeatureTap = audioFeatureTap
        
        let bufferSize = format.sampleRate * self.bufferSizeInSeconds * format.bytesPerFrame
        let lowWaterSize = format.sampleRate * self.lowWaterSizeInSeconds * format.bytesPerFrame
        
        var notifyLowWater: () -> Void = { }
        
        self.bufferContext = AudioPlayerRendererBufferContext(AudioPlayerRendererBufferState(clock: clock, buffer: PCMRingBuffer(size: bufferSize), lowWaterSize: lowWaterSize, notifyLowWater: {
            notifyLowWater()
        }, updatedRate: {
            updatedRate()
        }))
        
        notifyLowWater = { [weak self] in
            audioPlayerRendererQueue.async {
                if let strongSelf = self {
                    strongSelf.checkBuffer()
                }
            }
        }
    }
    
    deinit {
        self.closeOutput()
    }
    
    fileprivate func setBaseRate(_ baseRate: Double) {
        if !self.baseRate.isEqual(to: baseRate) {
            self.baseRate = baseRate
            self.output?.setSpeed(baseRate)
            self.bufferContext.with { context in
                if case .playing = context.state {
                    context.state = .playing(rate: baseRate, didSetRate: false)
                }
            }
            self.resumeClockAfterAudioEnd()
        }
    }

    private func resumeClockAfterAudioEnd() {
        let changed = self.bufferContext.with { context -> Bool in
            guard context.reachedAudioEnd, case let .playing(rate, _) = context.state,
                  context.buffer.availableBytes == 0, context.overflowData.isEmpty,
                  context.clock.rate != rate else { return false }
            return context.clock.setRate(rate)
        }
        if changed {
            self.updatedRate()
        }
    }
    
    fileprivate func setRate(_ rate: Double) {
        assert(audioPlayerRendererQueue.isCurrent)
        
        let baseRate = self.baseRate
        
        if rate.isZero {
            self.scheduleIdleStop()
                if rate.isZero {
            self.scheduleIdleStop()
        } else {
            self.cancelIdleStop()
            if self.paused {
                self.start()
            } else if self.output == nil, self.silence == nil {
                self.openOutput()
            } else if let output = self.output, !self.isOutputStarted {
                if output.start() {
                    self.isOutputStarted = true
                } else {
                    self.closeOutput(clearBuffer: false)
                    self.openOutput()
                }
            }
        }
        
        self.bufferContext.with { context in
            if !rate.isZero {
                if case .playing = context.state {
                } else {
                    context.state = .playing(rate: baseRate, didSetRate: false)
                }
            } else {
                context.state = .paused
                context.clock.setRate(0.0)
            }
        }
        self.resumeClockAfterAudioEnd()
        self.updateSilence()
    }

    private func updateSilence() {
        guard self.output == nil, self.bufferContext.with({ $0.isPlaying }) else {
            self.silence = nil
            self.attempt = nil
            if self.output == nil { self.retry = OutputRetry() }
            return
        }
        guard self.silence == nil else { return }
        self.silence = SilentPlayback(queue: audioPlayerRendererQueue.queue) { [weak self] in
            guard let self else { return }
            if self.attempt == nil, self.retry.isDue(at: PlatformClock.now) {
                self.attemptOutput()
            }
            self.bufferContext.renderSilence()
        }
    }

    private func attemptOutput() {
        guard self.attempt == nil else { return }
        let attempt = OutputAttempt()
        self.attempt = attempt
        let (audio, format, speed, gain) = (self.audio, self.format, self.baseRate, perceptualAudioGain(for: self.volume))
        DispatchQueue.global().async { [weak self] in
            let output = audio.makeOutput(format, speed: speed, gain: gain, source: attempt)
            let isStarted = output?.start() ?? false
            if !isStarted { output?.close() }
            audioPlayerRendererQueue.queue.async {
                guard let self, self.attempt === attempt else {
                    DispatchQueue.global().async { output?.close() }
                    return
                }
                self.attempt = nil
                self.retry.hasOpened(at: PlatformClock.now)
                if isStarted, let output {
                    (self.output, self.isOutputStarted) = (output, true)
                    output.setSpeed(self.baseRate)
                    output.setVolume(perceptualAudioGain(for: self.volume))
                    attempt.play(self.bufferContext)
                    self.updateSilence()
                }
                if attempt.missedChange { self.outputChanged() }
            }
        }
    }

    private func scheduleIdleStop() {
        guard self.idleStopTimer == nil, self.output != nil, self.isOutputStarted else { return }
        let timer = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            self.idleStopTimer = nil
            let isPaused = self.bufferContext.with { context -> Bool in
                if case .paused = context.state {
                    return true
                } else {
                    return false
                }
            }
            if isPaused, let output = self.output, self.isOutputStarted {
                output.stop()
                self.isOutputStarted = false
            }
        }
        self.idleStopTimer = timer
        audioPlayerRendererQueue.queue.asyncAfter(deadline: .now() + AudioPlayerRendererContext.idleStopDelay, execute: timer)
    }

    private func cancelIdleStop() {
        self.idleStopTimer?.cancel()
        self.idleStopTimer = nil
    }
    
    fileprivate var isOutputRunning: Bool {
        return self.output?.isRunning ?? false
    }
    
    fileprivate func flushBuffers(at timestamp: Double, completion: () -> Void) {
        assert(audioPlayerRendererQueue.isCurrent)
        restartAudioFeatures = true
        
        func reposition() {
            self.bufferContext.with { context in
                context.reachedAudioEnd = false
                context.buffer.clear()
                context.bufferMaxChannelSampleIndex = 0
                context.notifiedLowWater = false
                context.overflowData = Data()
                context.overflowDataMaxChannelSampleIndex = 0
                context.playedInSilence = false
                if self.isOutputStarted, case .paused = context.state, context.clock.rate != 0 {
                    context.clock.setRate(0)
                }
                context.clock.setTime(timestamp)
            
                switch context.state {
                case let .playing(rate, _):
                    context.state = .playing(rate: rate, didSetRate: false)
                case .paused:
                    break
                }
            }
        }
        if let output = self.output {
            output.reset(reposition)
        } else {
            reposition()
        }
        
        completion()
    }
    
    fileprivate func start() {
        assert(audioPlayerRendererQueue.isCurrent)
        
        if self.paused {
            self.paused = false
            self.openOutput()
        }
    }
    
    fileprivate func stop() {
        assert(audioPlayerRendererQueue.isCurrent)
        
        if !self.paused {
            self.paused = true
            self.setRate(0.0)
            self.closeOutput()
        }
    }
    
    private func openOutput() {
        assert(audioPlayerRendererQueue.isCurrent)
        
        guard SilentPlayback.count == 0 else { return self.attemptOutput() }
        defer { self.retry.hasOpened(at: PlatformClock.now) }
        if self.output == nil {
            self.output = self.audio.makeOutput(format, speed: self.baseRate, gain: perceptualAudioGain(for: self.volume), source: self.bufferContext)
        }
        if let output = self.output {
            guard output.start() else {
                self.closeOutput(clearBuffer: false)
                return
            }
            self.isOutputStarted = true
        }
    }
    
    func setVolume(_ volume: Float)  {
        assert(audioPlayerRendererQueue.isCurrent)
        self.volume = volume
        self.output?.setVolume(perceptualAudioGain(for: self.volume))
    }
    
    func outputChanged() {
        assert(audioPlayerRendererQueue.isCurrent)
        guard !self.paused else { return }
        self.retry.hurry()
        guard self.silence == nil else {
            self.attempt?.missedChange = true
            return
        }
        let waits = self.isOutputStarted && !self.isOutputRunning && !self.retry.isDue(at: PlatformClock.now)
        self.closeOutput(clearBuffer: false)
        self.paused = true
        let resume = self.bufferContext.with { context -> Bool in
            guard case let .playing(rate, _) = context.state else { return false }
            if context.buffer.availableBytes > 0 {
                context.clock.setRate(0)
            }
            context.state = .playing(rate: rate, didSetRate: false)
            return true
        }
        if resume {
            if waits {
                self.paused = false
            } else {
                self.start()
            }
        }
        self.updateSilence()
    }

    private func closeOutput(clearBuffer: Bool = true) {
        self.cancelIdleStop()
        self.isOutputStarted = false
        
        if let output = self.output {
            if clearBuffer {
                self.bufferContext.with { context in
                    context.buffer.clear()
                }
            }
            output.close()
            self.output = nil
        }
    }
    
    func primeAudioFeatures() {
        assert(audioPlayerRendererQueue.isCurrent)
        guard let tap = audioFeatureTap, tap.tapIsActive else { return }
        let activation = tap.tapActivation
        guard primedAudioFeaturesActivation != activation else { return }
        primedAudioFeaturesActivation = activation
        restartAudioFeatures = true

        let (bytes, end, overflow) = bufferContext.unreadSamples
        if let bytes {
            tap.feedAudioTap(bytes, sampleIndex: end - Int64(bytes.count / PCMAudioChunk.bytesPerFrame), restart: true)
            restartAudioFeatures = false
        }
        if !overflow.isEmpty {
            tap.feedAudioTap(overflow, sampleIndex: end, restart: restartAudioFeatures)
            restartAudioFeatures = false
        }
    }

    func checkBuffer() {
        assert(audioPlayerRendererQueue.isCurrent)
        
        while true {
            let bytesToRequest = self.bufferContext.with { context -> Int in
                let availableBytes = context.buffer.availableBytes
                if availableBytes <= context.lowWaterSize {
                    return context.buffer.size - availableBytes
                } else {
                    return 0
                }
            }
            
            if bytesToRequest == 0 {
                self.bufferContext.with { context in
                    context.notifiedLowWater = false
                }
                break
            }
            
            let overflow = self.bufferContext.with { context -> (Data, Int64)? in
                let takeLength = min(context.overflowData.count, bytesToRequest)
                guard takeLength > 0 else { return nil }
                let start = context.overflowDataMaxChannelSampleIndex - Int64(context.overflowData.count / 4)
                if takeLength == context.overflowData.count {
                    let data = context.overflowData
                    context.overflowData = Data()
                    return (data, start)
                }
                let data = context.overflowData.subdata(in: 0 ..< takeLength)
                context.overflowData.removeSubrange(0 ..< takeLength)
                return (data, start)
            }
            if let (data, sampleIndex) = overflow {
                self.enqueueSamples(data, sampleIndex: sampleIndex)
                continue
            }
            
            if let requestingFramesContext = self.requestingFramesContext {
                guard !requestingFramesContext.isReading else { return }
                requestingFramesContext.isReading = true
                requestingFramesContext.queue.async { [weak self, weak requestingFramesContext] in
                    guard let requestingFramesContext else { return }
                    let takenFrame = requestingFramesContext.takeFrame()
                    audioPlayerRendererQueue.async {
                        guard let self, self.requestingFramesContext === requestingFramesContext else { return }
                        requestingFramesContext.isReading = false
                        switch takenFrame {
                        case let .frame(chunk):
                            let dataLength = chunk.samples.count
                            let takeLength = min(dataLength, bytesToRequest)
                            let bufferSampleIndex = chunk.sampleIndex ?? self.bufferContext.with { $0.bufferMaxChannelSampleIndex }
                            
                            self.primeAudioFeatures()
                            let samples = chunk.samples.prefix(takeLength)
                            let tail = chunk.samples.dropFirst(takeLength)
                            if let tap = self.audioFeatureTap, tap.tapIsActive {
                                tap.feedAudioTap(Data(samples), sampleIndex: bufferSampleIndex, restart: self.restartAudioFeatures)
                                self.restartAudioFeatures = false
                                if !tail.isEmpty {
                                    tap.feedAudioTap(Data(tail), sampleIndex: bufferSampleIndex + Int64(takeLength / PCMAudioChunk.bytesPerFrame), restart: false)
                                }
                            }
                            self.enqueueSamples(samples, sampleIndex: bufferSampleIndex)
                            
                            if !tail.isEmpty {
                                self.bufferContext.with { context in
                                    context.overflowDataMaxChannelSampleIndex = bufferSampleIndex + Int64(dataLength / PCMAudioChunk.bytesPerFrame)
                                    context.overflowData.append(tail)
                                }
                            }
                            
                            self.checkBuffer()
                        case .skipFrame:
                            self.checkBuffer()
                            break
                        case .noFrames:
                            self.requestingFramesContext = nil
                        case .finished:
                            self.requestingFramesContext = nil
                            self.bufferContext.with { $0.reachedAudioEnd = true }
                            self.resumeClockAfterAudioEnd()
                        }
                    }
                }
            } else {
                self.bufferContext.with { context in
                    context.notifiedLowWater = false
                }
            }
            
            break
        }
    }
    
    private func enqueueSamples(_ data: Data, sampleIndex: Int64) {
        assert(audioPlayerRendererQueue.isCurrent)
        
        self.bufferContext.with { context in
            context.buffer.enqueue(data, count: data.count)
            context.bufferMaxChannelSampleIndex = sampleIndex + Int64(data.count / PCMAudioChunk.bytesPerFrame)
        }
    }
    
    fileprivate func beginRequestingFrames(queue: DispatchQueue, takeFrame: @escaping () -> PCMAudioResult) {
        assert(audioPlayerRendererQueue.isCurrent)
        
        if let _ = self.requestingFramesContext {
            return
        }
        
        self.bufferContext.with { $0.reachedAudioEnd = false }
        self.requestingFramesContext = RequestingFramesContext(queue: queue, takeFrame: takeFrame)
        
        self.checkBuffer()
    }
    
    func endRequestingFrames() {
        assert(audioPlayerRendererQueue.isCurrent)
        
        self.requestingFramesContext = nil
    }
}

public final class MediaPlayerAudioRenderer {
    private var context: AudioPlayerRendererContext?
    private var outputObservers: [NSObjectProtocol] = []
    
    public let clock: PlatformMediaClock
    
    public init(playAndRecord _: Bool, forceAudioToSpeaker _: Bool, baseRate: Double, volume: Float, audioFeatureTap: (any MediaPlayerAudioTap)? = nil, audio: PlatformAudio = Platform.current.audio, updatedRate: @escaping () -> Void, audioPaused _: @escaping () -> Void) {
        
        
        audioPlayerRendererQueue.drain()
        
        let clock = audio.makeOutputClock()
        self.clock = clock
        clock.setRate(baseRate)
        audioPlayerRendererQueue.async {
            let context = AudioPlayerRendererContext(clock: clock, audio: audio, baseRate: baseRate, volume: volume, audioFeatureTap: audioFeatureTap, updatedRate: updatedRate)
            self.context = context
            context.setVolume(volume)
        }
        
        AudioListener.retainOutputListener()

        outputObservers = [AudioNotification.audioOutputDeviceDidChange, .mixStereo].map { change in
            NotificationCenter.default.addObserver(forName: change.notificationName, object: nil, queue: nil) { [weak self] _ in
                audioPlayerRendererQueue.queue.async { self?.context?.outputChanged() }
            }
        }
    }

    deinit {
        outputObservers.forEach(NotificationCenter.default.removeObserver)
        AudioListener.releaseOutputListener()
        let handoff = QueueHandoff(self.context)
        self.context = nil
        audioPlayerRendererQueue.async {
            _ = handoff.take()
        }
    }
    
    private func withContext(_ action: @escaping (AudioPlayerRendererContext) -> Void) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                action(context)
            }
        }
    }

    public func start() {
        self.withContext { context in
            guard context.paused else { return }
            context.start()
            context.setRate(0)
        }
    }
    
    public func stop() {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.stop()
            }
        }
    }
    
    public func setVolume(_ volume: Float) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.setVolume(volume)
            }
        }
    }
    
    public func setRate(_ rate: Double) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.setRate(rate)
            }
        }
    }
    
    public func isOutputRunning(_ completion: @escaping (Bool) -> Void) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                completion(context.isOutputRunning)
            } else {
                completion(false)
            }
        }
    }
    
    public func setBaseRate(_ baseRate: Double) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.setBaseRate(baseRate)
            }
        }
    }
    
    public func primeAudioFeatures() {
        audioPlayerRendererQueue.async { [weak self] in
            self?.context?.primeAudioFeatures()
        }
    }

    public func beginRequestingFrames(queue: DispatchQueue, takeFrame: @escaping () -> PCMAudioResult) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.beginRequestingFrames(queue: queue, takeFrame: takeFrame)
            }
        }
    }

    public func endRequestingFrames() {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.endRequestingFrames()
            }
        }
    }


    public func flushBuffers(at timestamp: Double, completion: @escaping () -> Void) {
        audioPlayerRendererQueue.async {
            if let context = self.context {
                context.flushBuffers(at: timestamp, completion: completion)
            }
        }
    }
}
