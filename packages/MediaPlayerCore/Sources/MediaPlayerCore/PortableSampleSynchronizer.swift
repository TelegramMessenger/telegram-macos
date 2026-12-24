#if !canImport(AppKit)
import Foundation
import LoomUI
import PlatformServices

public final class PortableSamplePlayback: PlatformSamplePlayback {
    public let sampleBuffers: any PlatformSampleBuffers = PortableSampleBuffers()

    public init() {}

    public func makeSampleSynchronizer(videoDisplay: AnyObject?) -> (any PlatformSampleSynchronizer)? {
        PortableSampleSynchronizer(videoDisplay: videoDisplay as? LoomVideoLayer ?? LoomEffects.videoLayer(), sound: PortableSoundClock(audio: Platform.current.audio))
    }
}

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
        guard let queue = sound.addSound(PortableSampleAudio.format, muted: muted, volume: volume) else { return nil }
        let audio = PortableSampleAudio(queue)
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
#endif
