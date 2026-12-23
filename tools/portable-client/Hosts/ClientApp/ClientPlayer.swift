import CLoomHost
import ClientNative
import Foundation
import MediaPlayback
import Postbox

final class ClientPlayer {
    enum State: String { case fetching, playing, paused }

    private static let ahead = 1.5

    let key: String
    let name: String
    let message: MessageId?
    let film: ClientFilm
    private(set) var state = State.fetching
    private(set) var duration: Double
    private let changed: () -> Void
    private let ended: () -> Void
    private var timer: ClientTimer?
    private var base = 0.0
    private var since: Double?
    private var next: Int64 = 0
    private var isAsking = false
    private var isDrained = true
    private var isAudible = false
    private var isMuted = false
    private var hasStarted = false
    private var generation = 0

    init(_ session: PlaybackSession, key: String, name: String, message: MessageId? = nil, duration: Double, changed: @escaping () -> Void, ended: @escaping () -> Void) {
        (self.key, self.name, self.message, self.duration, self.changed, self.ended) = (key, name, message, duration, changed, ended)
        film = ClientFilm(session, loops: false)
        session.open { [weak self] info in
            guard let self else { return }
            guard let info else { return self.finish() }
            if info.duration > 0 { self.duration = Double(info.duration) / 1_000_000 }
            let isAudible = info.hasAudio && !self.isMuted
            (self.isAudible, self.isDrained) = (isAudible, !isAudible)
            if self.state == .fetching { self.state = .playing }
            self.timer = ClientTimer(0.05, repeats: true) { [weak self] in self?.tick() }
            self.tick()
        }
    }

    deinit { client_sound_stop() }

    var position: Double {
        if isAudible { return min(duration, base + client_sound_played()) }
        return min(duration, base + (since.map { ClientPictures.now - $0 } ?? 0))
    }

    var progress: Double { progress(at: position) }

    func toggle() {
        guard state != .fetching else { return }
        let paused = state == .playing
        if !isAudible { (base, since) = (position, paused ? nil : ClientPictures.now) }
        client_sound_pause(paused)
        state = paused ? .paused : .playing
        changed()
        loom_host_redraw()
    }

    func seek(_ share: Double) {
        guard state != .fetching else { return }
        base = max(0, min(1, share)) * duration
        since = state == .playing && !isAudible ? ClientPictures.now : nil
        next = Int64(base * 1_000_000)
        generation += 1
        (isAsking, isDrained) = (false, !isAudible)
        client_sound_clear()
        film.rewind(to: next)
        tick()
    }

    func mute(_ muted: Bool) {
        guard muted != isMuted else { return }
        isMuted = muted
        guard state != .fetching, film.session.info?.hasAudio == true else { return }
        if muted { return goSilent() }
        let position = position
        (isAudible, hasStarted) = (true, false)
        seek(progress(at: position))
    }

    private func progress(at position: Double) -> Double { duration > 0 ? position / duration : 0 }

    private func finish() {
        timer = nil
        ended()
    }

    private func tick() {
        if isAudible { listen() } else if state == .playing, since == nil { since = ClientPictures.now }
        if isAudible, isDrained, state == .playing, client_sound_queued() == 0 {
            guard film.session.info?.hasPicture == true, duration - position > 0.2 else { return finish() }
            goSilent()
        }
        if !isAudible, state == .playing, position >= duration { return finish() }
        changed()
        if film.session.info?.hasPicture == true, state == .playing { loom_host_redraw() }
    }

    private func goSilent() {
        base = position
        (isAudible, isDrained, since) = (false, true, state == .playing ? ClientPictures.now : nil)
        client_sound_stop()
    }

    private func listen() {
        if hasStarted, client_sound_state() == 2 {
            return goSilent()
        }
        guard !isAsking, !isDrained, client_sound_queued() < Self.ahead else { return }
        isAsking = true
        let generation = generation
        film.session.sound(from: next, count: 24_000) { [weak self] sound in
            guard let self, self.generation == generation else { return }
            self.isAsking = false
            guard let sound else { return self.hasStarted ? self.isDrained = true : self.goSilent() }
            if !self.hasStarted {
                self.hasStarted = client_sound_start(UInt32(sound.rate), UInt32(sound.channels))
                client_sound_pause(self.state == .paused)
            }
            if !sound.samples.isEmpty { _ = client_sound_play(sound.samples, sound.samples.count) }
            self.isDrained = sound.ended
            self.next = max(self.next + 1, sound.end)
        }
    }
}
