#if !canImport(AppKit)
import Foundation
import MediaDecodeXPC
import PlatformServices

final class PortableSampleAudio: PlatformAudioSampleQueue {
    static let format = PlatformPCMFormat(sampleRate: Int(PortableSample.sampleRate), channels: PortableSample.channels)

    let sound: PortableSoundQueue
    private let requests = PortableSampleRequests()

    init(_ sound: PortableSoundQueue) {
        self.sound = sound
        sound.onRoom = { [weak self] in self?.ask() }
    }

    var isReadyForMoreMediaData: Bool { sound.hasRoom }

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
        sound.append(audio.data.prefix(audio.frames * Self.format.bytesPerFrame), at: buffer.position.seconds)
    }

    func flush() {
        sound.flush()
    }

    func flushAndRemoveImage() {
        sound.flush()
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
