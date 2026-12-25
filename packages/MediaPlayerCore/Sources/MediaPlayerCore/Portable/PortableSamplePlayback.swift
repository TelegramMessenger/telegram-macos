import Foundation
import LoomUI
import MediaDecodeXPC
import MediaPlayerAudio
import PlatformServices

final class PortableSampleSynchronizer: PlatformSampleSynchronizer {
    let video: PortableSampleVideoQueue
    private let sound: PortableSoundClock
    private let lock = NSLock()
    private var audio: PortableSampleAudio?
    private var isClosed = false

    init(videoDisplay: LoomVideoLayer, sound: PortableSoundClock,
         schedule: @escaping (Double, @escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }) {
        self.sound = sound
        video = PortableSampleVideoQueue(videoDisplay, layer: PortableSampleVideoLayer(videoDisplay, schedule: schedule), clock: sound.clock)
        sound.onMove = { [weak video] in video?.clockChanged() }
    }

    deinit {
        shutdown()
    }

    var rate: Float { sound.rate }
    var currentTimeSeconds: Double { sound.seconds }
    var videoQueue: any PlatformSampleQueue { video }
    var seekFrameDisplay: PlatformVideoFrameDisplay<AnyObject>? { video.frameDisplay }

    func setRate(_ rate: Float, atSeconds seconds: Double?) {
        sound.setRate(rate, atSeconds: seconds)
    }

    func attachAudio(muted: Bool, volume: Float) -> (any PlatformAudioSampleQueue)? {
        guard let audio = PortableSampleAudio(sound, muted: muted, volume: volume) else { return nil }
        let previous = lock.withLock {
            let previous = self.audio
            self.audio = audio
            return previous
        }
        previous?.stopRequestingMediaData()
        return audio
    }

    func detachAudio(_ detached: any PlatformAudioSampleQueue) {
        let found: PortableSampleAudio? = lock.withLock {
            guard let audio, audio === detached else { return nil }
            self.audio = nil
            return audio
        }
        guard let found else { return }
        found.stopRequestingMediaData()
        sound.removeSound(found.sound)
    }

    func shutdown() {
        let taken: PortableSampleAudio?? = lock.withLock {
            guard !isClosed else { return nil }
            isClosed = true
            defer { audio = nil }
            return .some(audio)
        }
        guard let taken else { return }
        sound.shutdown()
        taken?.stopRequestingMediaData()
        video.close()
    }
}

final class PortableSample {
    static let sampleRate = Int32(PCMAudioChunk.sampleRate)
    static let channels = PCMAudioChunk.channels
    static let bytesPerFrame = PCMAudioChunk.bytesPerFrame

    let buffer: MediaDecodeSampleBuffer
    let display: PlatformSampleDisplay

    init(_ buffer: MediaDecodeSampleBuffer, display: PlatformSampleDisplay) {
        (self.buffer, self.display) = (buffer, display)
    }

    static func read(_ sample: AnyObject) -> (buffer: MediaDecodeSampleBuffer, display: PlatformSampleDisplay)? {
        if let marked = sample as? PortableSample { return (marked.buffer, marked.display) }
        return (sample as? MediaDecodeSampleBuffer).map { ($0, .normal) }
    }

    static func audio(_ buffer: MediaDecodeSampleBuffer) -> (data: Data, frames: Int)? {
        guard case let .audio(data, count) = buffer.content, count > 0, data.count >= count * bytesPerFrame, buffer.position.isNumeric else { return nil }
        return (data, count)
    }

    static func picture(_ buffer: MediaDecodeSampleBuffer) -> MediaPlaneBuffer? {
        guard case let .video(picture) = buffer.content else { return nil }
        return picture
    }

    static func wrap(_ buffer: MediaDecodeSampleBuffer, display: PlatformSampleDisplay) -> AnyObject {
        display == .normal ? buffer : PortableSample(buffer, display: display)
    }
}

final class PortableAudioSampleNormalizer: PlatformAudioSampleNormalizer {
    private var continuity = PlatformAudioContinuity<MediaTime>()

    func reset() {
        continuity.reset()
    }

    func normalize(_ sample: AnyObject) -> AnyObject {
        guard let (buffer, display) = PortableSample.read(sample), let audio = PortableSample.audio(buffer) else {
            continuity.reset()
            return sample
        }
        var normalized = sample
        continuity.add(Int64(audio.frames), sampleRate: PortableSample.sampleRate, at: buffer.position,
                       expected: { $0 + MediaTime(value: $1, timescale: $2) },
                       seconds: { ($1 - $0).seconds }) { due in
            guard due != buffer.position else { return true }
            normalized = PortableSample.wrap(MediaDecodeSampleBuffer(buffer.content, position: due, duration: buffer.duration), display: display)
            return true
        }
        return normalized
    }
}

final class PortableSampleBuffers: PlatformSampleBuffers {
    static let shared = PortableSampleBuffers()

    func sampleForImmediateDisplay(_ sample: AnyObject) -> AnyObject? {
        PortableSample.read(sample).map { PortableSample($0.buffer, display: .immediate) }
    }

    func sampleMarkedDoNotDisplay(_ sample: AnyObject) -> AnyObject? {
        PortableSample.read(sample).map { PortableSample($0.buffer, display: .hidden) }
    }

    func sampleShifted(_ sample: AnyObject, bySeconds seconds: Double) -> AnyObject? {
        guard let (buffer, display) = PortableSample.read(sample), buffer.position.isNumeric,
              let ticks = Int64(exactly: (seconds * Double(buffer.position.timescale)).rounded()) else { return nil }
        let position = buffer.position + MediaTime(value: ticks, timescale: buffer.position.timescale)
        return PortableSample.wrap(MediaDecodeSampleBuffer(buffer.content, position: position, duration: buffer.duration), display: display)
    }

    func isVideoPreroll(_ sample: AnyObject, before: Double?, seekingVideo: Bool) -> Bool {
        guard let before, let (buffer, _) = PortableSample.read(sample) else { return false }
        return PlatformSampleRules.isPreroll(start: buffer.position.seconds, before: before, seekingVideo: seekingVideo,
                                             isPicture: { PortableSample.picture(buffer) != nil },
                                             end: { (buffer.position + buffer.duration).seconds })
    }

    func audioSampleAfterSeek(_ sample: AnyObject, from: Double?) -> AnyObject? {
        guard let from else { return sample }
        guard let (buffer, display) = PortableSample.read(sample) else { return nil }
        let start = buffer.position.seconds, audio = PortableSample.audio(buffer)
        let length = audio.map { MediaTime(value: Int64($0.frames), timescale: PortableSample.sampleRate) } ?? buffer.duration
        return PlatformSampleRules.audioAfterSeek(sample, from: from, start: start,
                                                  end: { (buffer.position + length).seconds },
                                                  count: { audio?.frames ?? 1 },
                                                  time: { start + Double($0) / Double(PortableSample.sampleRate) },
                                                  tail: { first, count in
            guard let audio else { return nil }
            let skipped = MediaTime(value: Int64(first), timescale: PortableSample.sampleRate)
            let data = Data(audio.data.dropFirst(first * PortableSample.bytesPerFrame).prefix(count * PortableSample.bytesPerFrame))
            return PortableSample.wrap(MediaDecodeSampleBuffer(.audio(data, sampleCount: count), position: buffer.position + skipped,
                                                               duration: MediaTime(value: Int64(count), timescale: PortableSample.sampleRate)), display: display)
        })
    }

    func videoPresentationDimensions(_ sample: AnyObject) -> CGSize {
        guard let (buffer, _) = PortableSample.read(sample), let picture = PortableSample.picture(buffer) else { return .zero }
        return CGSize(width: picture.width, height: picture.height)
    }

    func hasVideoImageBuffer(_ sample: AnyObject) -> Bool {
        PortableSample.read(sample).map { PortableSample.picture($0.buffer) != nil } ?? false
    }

    func makeAudioNormalizer() -> any PlatformAudioSampleNormalizer {
        PortableAudioSampleNormalizer()
    }
}

final class PortableSampleAudio: PlatformAudioSampleQueue {
    static let format = PlatformPCMFormat(sampleRate: Int(PortableSample.sampleRate), channels: PortableSample.channels)

    let sound: PortableSoundQueue
    private let requests: PortableSampleRequests
    private let lock = NSLock()

    init?(_ clock: PortableSoundClock, muted: Bool, volume: Float) {
        let requests = PortableSampleRequests()
        guard let sound = clock.addSound(Self.format, muted: muted, volume: volume, onRoom: { [weak requests] sound in
            requests?.ask(while: { sound.hasRoom })
        }) else { return nil }
        (self.sound, self.requests) = (sound, requests)
    }

    var isReadyForMoreMediaData: Bool { !requests.isOutdated && sound.hasRoom }

    var isMuted: Bool {
        get { sound.isMuted }
        set { sound.isMuted = newValue }
    }

    var volume: Float {
        get { sound.volume }
        set { sound.volume = newValue }
    }

    func enqueue(_ sample: AnyObject) {
        guard let (buffer, display) = PortableSample.read(sample), display != .hidden, let audio = PortableSample.audio(buffer) else { return }
        lock.withLock {
            guard !requests.isOutdated else { return }
            sound.append(audio.data.prefix(audio.frames * Self.format.bytesPerFrame), at: buffer.position.seconds)
        }
    }

    func flush() {
        lock.withLock {
            requests.flushed()
            sound.flush()
        }
    }

    func flushAndRemoveImage() {
        flush()
    }

    func stopRequestingMediaData() {
        requests.stop()
    }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        requests.request(on: queue, using: block)
        ask()
    }

    private func ask() {
        requests.ask(while: { sound.hasRoom })
    }
}

final class PortableSampleVideoQueue: PlatformSampleQueue {
    private static let capacity = 2

    private let display: LoomVideoLayer
    private let layer: PortableSampleVideoLayer
    private let requests = PortableSampleRequests()
    private let lock = NSLock()
    private var pending: [(buffer: MediaDecodeSampleBuffer, display: PlatformSampleDisplay)] = []
    private var generation = 0
    private var isPumping = false
    private var isClosed = false
    private var appliedGeneration = 0
    private var newest: MediaTime?
    private var awaited: (buffer: MediaDecodeSampleBuffer, id: UInt32)?
    private var lastID: UInt32 = 0
    private var shownID: UInt32?

    init(_ display: LoomVideoLayer, layer: PortableSampleVideoLayer, clock: PortableMediaClock) {
        self.display = display
        self.layer = layer
        layer.presented = { [weak self] in self?.presented($0) }
        layer.clock = clock
    }

    var isReadyForMoreMediaData: Bool { lock.withLock { !isClosed && !requests.isOutdated && pending.count < Self.capacity } }

    var frameDisplay: PlatformVideoFrameDisplay<AnyObject> {
        PlatformVideoFrameDisplay(
            enqueue: { [weak self] in self?.enqueueAwaited($0) },
            displayedFrame: { [weak self] in (true, self?.lock.withLock { self?.shownID }) },
            isReadyForDisplay: { [weak self] in self?.display.contents != nil })
    }

    func enqueue(_ sample: AnyObject) {
        guard let sample = PortableSample.read(sample), PortableSample.picture(sample.buffer) != nil else { return }
        lock.withLock {
            guard !isClosed, !requests.isOutdated else { return }
            if sample.display == .normal {
                guard newest.map({ sample.buffer.position > $0 }) ?? true else { return }
                newest = sample.buffer.position
            }
            pending.append(sample)
            guard !isPumping else { return }
            isPumping = true
            DispatchQueue.main.async { self.pump() }
        }
    }

    func flush() {
        discard { $0.flush() }
    }

    func flushAndRemoveImage() {
        discard { $0.flushAndRemoveImage() }
    }

    func stopRequestingMediaData() {
        requests.stop()
    }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping () -> Void) {
        guard !lock.withLock({ isClosed }) else { return }
        requests.request(on: queue, using: block)
        ask()
    }

    func clockChanged() {
        onMain { self.layer.advance() }
    }

    func close() {
        lock.withLock { isClosed = true }
        requests.stop()
        discard { $0.flush() }
    }

    private func enqueueAwaited(_ sample: AnyObject) -> UInt32? {
        guard let buffer = PortableSample.read(sample)?.buffer else { return nil }
        let id: UInt32 = lock.withLock {
            lastID &+= 1
            awaited = (buffer, lastID)
            return lastID
        }
        enqueue(sample)
        return id
    }

    private func presented(_ buffer: MediaDecodeSampleBuffer) {
        lock.withLock {
            guard let awaited, awaited.buffer === buffer else { return }
            shownID = awaited.id
            self.awaited = nil
        }
    }

    private func discard(_ flush: @escaping (PortableSampleVideoLayer) -> Void) {
        let generation: Int = lock.withLock {
            requests.flushed()
            self.generation += 1
            pending.removeAll()
            (awaited, newest) = (nil, nil)
            return self.generation
        }
        onMain {
            flush(self.layer)
            self.appliedGeneration = generation
            self.pump()
        }
    }

    private func pump() {
        lock.withLock { isPumping = false }
        while layer.isReadyForMoreMediaData {
            let next: (buffer: MediaDecodeSampleBuffer, display: PlatformSampleDisplay)? = lock.withLock {
                guard !isClosed, appliedGeneration == generation, !pending.isEmpty else { return nil }
                return pending.removeFirst()
            }
            guard let next else { break }
            if next.display != .normal { layer.mark(next.buffer, display: next.display, resetsDecoder: false) }
            layer.enqueue(next.buffer)
        }
        if lock.withLock({ !pending.isEmpty }) {
            layer.requestMediaDataWhenReady(on: .main) { [weak self] in self?.pump() }
        } else {
            layer.stopRequestingMediaData()
        }
        ask()
    }

    private func ask() {
        requests.ask(while: { isReadyForMoreMediaData })
    }

    private func onMain(_ body: @escaping () -> Void) {
        if Thread.isMainThread { body() } else { DispatchQueue.main.async(execute: body) }
    }
}
