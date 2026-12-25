#if !canImport(AppKit)
import Foundation
import MediaDecodeXPC
import PlatformServices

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
#endif
