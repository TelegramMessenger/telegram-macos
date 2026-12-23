import CLoomHost
import ClientNative
import Foundation
import MediaPlayback
import Postbox

final class ClientPlayer {
    enum State: String { case fetching, playing, paused }

    private static let ahead = 1.5
    private static weak var sounding: ClientPlayer?

    let key: String
    let name: String
    let message: MessageId
    let film: ClientFilm
    private(set) var state = State.fetching
    private(set) var duration: Double
    private let changed: () -> Void
    private let ended: () -> Void
    private var timer: ClientTimer?
    private var isPaused = false
    private(set) var rate = 1.0
    private var volume: Float = 1
    private var base = 0.0
    private var since: Double?
    private var next: Int64 = 0
    private var isAsking = false
    private var isDrained = true
    private var isAudible = false
    private var hasStarted = false
    private var generation = 0

    init(_ session: PlaybackSession, item: ClientItem, message: MessageId, changed: @escaping () -> Void, ended: @escaping () -> Void) {
        (key, name, self.message, duration, self.changed, self.ended) = (item.key, item.name, message, item.duration, changed, ended)
        film = ClientFilm(session, loops: false)
        session.open { [weak self] info in
            guard let self else { return }
            guard let info else { return self.finish() }
            if info.duration > 0 { self.duration = Double(info.duration) / 1_000_000 }
            (self.isAudible, self.isDrained) = (info.hasAudio, !info.hasAudio)
            self.state = self.isPaused ? .paused : .playing
            self.timer = ClientTimer(0.05, repeats: true) { [weak self] in self?.tick() }
            self.tick()
        }
    }

    deinit { if Self.sounding == nil { client_sound_stop() } }

    var position: Double {
        if isAudible { return min(duration, base + (hasStarted ? client_sound_played() : 0)) }
        return min(duration, base + (since.map { (ClientPictures.now - $0) * rate } ?? 0))
    }

    var progress: Double { duration > 0 ? position / duration : 0 }

    func pause(_ paused: Bool) {
        isPaused = paused
        guard state != .fetching, paused != (state == .paused) else { return }
        if !isAudible { (base, since) = (position, paused ? nil : ClientPictures.now) }
        if hasStarted { client_sound_pause(paused) }
        state = paused ? .paused : .playing
        changed()
        loom_host_redraw()
    }

    func adjust(rate: Double, volume: Float) {
        if !isAudible { (base, since) = (position, since.map { _ in ClientPictures.now }) }
        (self.rate, self.volume) = (rate, volume)
        if hasStarted { client_sound_adjust(rate, volume) }
    }

    func seek(_ share: Double) {
        guard state != .fetching else { return }
        base = max(0, min(1, share)) * duration
        since = state == .playing && !isAudible ? ClientPictures.now : nil
        next = Int64(base * 1_000_000)
        generation += 1
        (isAsking, isDrained) = (false, !isAudible)
        if hasStarted { client_sound_clear() }
        film.rewind(to: next)
        tick()
        loom_host_redraw()
    }

    private func finish() {
        timer = nil
        ended()
    }

    private func tick() {
        if isAudible { listen() } else if state == .playing, since == nil { since = ClientPictures.now }
        if isAudible, isDrained, state == .playing, !hasStarted || client_sound_queued() == 0 {
            guard film.session.info?.hasPicture == true, duration - position > 0.2 else { return finish() }
            goSilent()
        }
        if !isAudible, state == .playing, position >= duration { return finish() }
        changed()
        if film.session.info?.hasPicture == true, state == .playing { loom_host_redraw() }
    }

    private func goSilent() {
        base = position
        if hasStarted { client_sound_stop() }
        (isAudible, isDrained, hasStarted, since) = (false, true, false, state == .playing ? ClientPictures.now : nil)
    }

    private func yield() {
        guard hasStarted else { return }
        base = position
        next = Int64(base * 1_000_000)
        generation += 1
        (isAsking, isDrained, hasStarted) = (false, false, false)
        pause(true)
    }

    private func start(_ sound: PlaybackSound) {
        if Self.sounding !== self { Self.sounding?.yield() }
        Self.sounding = self
        hasStarted = client_sound_start(UInt32(sound.rate), UInt32(sound.channels))
        client_sound_adjust(rate, volume)
    }

    private func listen() {
        if hasStarted, client_sound_state() == 2 {
            return goSilent()
        }
        guard !isAsking, !isDrained, hasStarted ? client_sound_queued() < Self.ahead * rate : state == .playing else { return }
        isAsking = true
        let generation = generation
        film.session.sound(from: next, count: 24_000) { [weak self] sound in
            guard let self, self.generation == generation else { return }
            self.isAsking = false
            guard let sound else { return self.hasStarted ? self.isDrained = true : self.goSilent() }
            guard self.hasStarted || self.state == .playing else { return }
            if !self.hasStarted { self.start(sound) }
            if !sound.samples.isEmpty { _ = client_sound_play(sound.samples, sound.samples.count) }
            self.isDrained = sound.ended
            self.next = max(self.next + 1, sound.end)
        }
    }
}
