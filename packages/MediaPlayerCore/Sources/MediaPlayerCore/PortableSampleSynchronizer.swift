#if !canImport(AppKit)
import Foundation
import LoomUI
import PlatformServices

public final class PortableSamplePlayback: PlatformSamplePlayback {
    public let sampleBuffers: any PlatformSampleBuffers = PortableSampleBuffers()

    public init() {}

    public func makeSampleSynchronizer(videoDisplay: AnyObject?) -> (any PlatformSampleSynchronizer)? {
        PortableSampleSynchronizer(videoDisplay: videoDisplay as? LoomVideoLayer ?? LoomEffects.videoLayer(), audio: Platform.current.audio)
    }
}

final class PortableSampleSynchronizer: PlatformSampleSynchronizer {
    let video: PortableSampleVideoQueue
    let speaker: PortableSampleSpeaker
    private let clock: PortableSampleClock
    private let now: () -> Double
    private let lock = NSLock()
    private var sound: PortableSampleAudio?
    private var observation: PlatformObservation?
    private var isClosed = false

    init(videoDisplay: LoomVideoLayer, audio: PlatformAudio, interval: Double? = 0.02,
         now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
         schedule: @escaping (Double, @escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }) {
        let clock = PortableSampleClock(now: now)
        (self.clock, self.now) = (clock, now)
        video = PortableSampleVideoQueue(videoDisplay, layer: PortableSampleVideoLayer(videoDisplay, schedule: schedule), clock: clock)
        speaker = PortableSampleSpeaker(audio: audio, clock: clock, interval: interval, now: now)
        observation = audio.observeDefaultOutput { [weak speaker] in speaker?.reopen() }
    }

    deinit {
        shutdown()
    }

    var rate: Float { Float(clock.requestedRate) }
    var currentTimeSeconds: Double { clock.seconds }
    var videoQueue: any PlatformSampleQueue { video }
    var seekFrameDisplay: PlatformVideoFrameDisplay<AnyObject>? { video.frameDisplay }

    func setRate(_ rate: Float, atSeconds seconds: Double?) {
        let (closed, sound) = lock.withLock { (isClosed, self.sound) }
        guard !closed, rate.isFinite else { return }
        let wanted = max(0, Double(rate))
        let before = clock.requestedRate
        _ = clock.change(rate: wanted, at: seconds)
        if seconds != nil { sound?.forget() }
        if wanted == 0 {
            sound?.pause()
        } else if before == 0 || seconds != nil {
            sound?.hold()
        } else if before != wanted {
            sound?.rescale(by: wanted / before)
        }
        speaker.update()
        video.clockChanged()
    }

    func attachAudio(muted: Bool, volume: Float) -> (any PlatformAudioSampleQueue)? {
        let sound = PortableSampleAudio(clock: clock, muted: muted, volume: volume, now: now)
        sound.onGain = { [weak speaker] in speaker?.update() }
        sound.onFlush = { [weak speaker] in speaker?.reset() }
        sound.onClock = { [weak video] in video?.clockChanged() }
        let (closed, previous) = lock.withLock {
            let previous = self.sound
            if !isClosed { self.sound = sound }
            return (isClosed, previous)
        }
        guard !closed else { return nil }
        previous?.close()
        if clock.requestedRate > 0 { sound.hold() }
        speaker.play(sound)
        return sound
    }

    func detachAudio(_ audio: any PlatformAudioSampleQueue) {
        let detached: PortableSampleAudio? = lock.withLock {
            guard let sound, sound === audio else { return nil }
            self.sound = nil
            return sound
        }
        guard let detached else { return }
        detached.close()
        clock.release()
        speaker.play(nil)
        video.clockChanged()
    }

    func shutdown() {
        let taken: (sound: PortableSampleAudio?, observation: PlatformObservation?)? = lock.withLock {
            guard !isClosed else { return nil }
            isClosed = true
            defer { (sound, observation) = (nil, nil) }
            return (sound, observation)
        }
        guard let taken else { return }
        taken.observation?.cancel()
        _ = clock.change(rate: 0, at: nil)
        taken.sound?.close()
        video.close()
        speaker.close()
    }
}
#endif
