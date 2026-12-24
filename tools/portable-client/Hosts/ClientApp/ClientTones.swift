import ClientNative
import Foundation
import MediaPlayback

final class ClientTones {
    private static let ahead = 1.5

    private let folder: URL
    private var tone: CallTone?
    private var session: PlaybackSession?
    private var samples: [Int16] = []
    private var format: (rate: Int, channels: Int)?
    private var left = 0
    private var timer: ClientTimer?

    init(_ folder: URL) { self.folder = folder }

    deinit { stop() }

    func play(_ next: CallTone?) {
        guard next != tone else { return }
        tone = next
        play(next?.sound ?? ("", "", 0))
    }

    func play(_ sound: (name: String, type: String, repeats: Int)) {
        stop()
        let path = folder.appendingPathComponent("\(sound.name).\(sound.type)").path
        guard !sound.name.isEmpty, let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber else { return }
        left = sound.repeats < 0 ? .max : sound.repeats + 1
        let session = PlaybackSession(size: size.int64Value, edge: 1, rate: 1, source: PlaybackSession.file(path))
        self.session = session
        session.open { [weak self, weak session] info in if info?.hasAudio == true, let session { self?.read(session, from: 0) } }
    }

    private func read(_ session: PlaybackSession, from start: Int64) {
        session.sound(from: start, count: 24_000) { [weak self] sound in
            guard let self, self.session === session, let sound else { return }
            self.format = self.format ?? (sound.rate, sound.channels)
            self.samples += sound.samples
            guard sound.ended || sound.samples.isEmpty else { return self.read(session, from: max(start + 1, sound.end)) }
            self.begin()
        }
    }

    private func begin() {
        session = nil
        guard let format, !samples.isEmpty, client_sound_start(UInt32(format.rate), UInt32(format.channels)) else { return }
        timer = ClientTimer(0.25, repeats: true) { [weak self] in self?.fill() }
        fill()
    }

    private func fill() {
        while left > 0, client_sound_queued() < Self.ahead {
            guard client_sound_play(samples, samples.count) else { return stop() }
            left -= 1
        }
        if left == 0, client_sound_queued() == 0 { stop() }
    }

    private func stop() {
        if timer != nil { client_sound_stop() }
        (session, timer, samples, format, left) = (nil, nil, [], nil, 0)
    }
}
