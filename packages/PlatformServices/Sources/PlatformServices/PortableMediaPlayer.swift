import Foundation
import TelegramRust

public final class PortableMediaPlayer: PlatformMediaPlayer, PlatformLoopingVideoPlayer {
    typealias Schedule = (Double, @escaping () -> Void) -> PlatformObservation

    final class Screen: PlatformVideoSurface {
        private let surface: PlatformVideoSurface
        private let lock = NSLock()
        private var isOpen = true

        init(_ surface: PlatformVideoSurface) { self.surface = surface }

        func show(_ frame: PlatformVideoFrame) { lock.withLock { if isOpen { surface.show(frame) } } }
        func clear() { lock.withLock { if isOpen { surface.clear() } } }
        var isShown: Bool { surface.isShown }

        func close() {
            lock.withLock {
                guard isOpen else { return }
                isOpen = false
                surface.clear()
            }
        }
    }

    private enum Command: UInt64 { case load, unload, ready, ended, failed, play, pause, end, seek, sought, due, volume, muted, mix, loop }
    private enum Effect: UInt64 { case play = 1, pause, move, wake, cancel, report, answer, refuse, tick, end, volume }

    private final class Item {
        let screen: Screen
        let film: MediaFilm
        var movie: PortableMoviePlayback?

        init(_ screen: Screen, _ film: MediaFilm) { (self.screen, self.film) = (screen, film) }
    }

    private final class Ticker {
        let interval: Double
        let handler: (Double) -> Void
        var next: PlatformObservation?

        init(_ interval: Double, _ handler: @escaping (Double) -> Void) { (self.interval, self.handler) = (interval, handler) }
    }

    private let surface: PlatformVideoSurface
    private let decoder: PlatformMediaDecoding
    private let pictures: PlatformPictures
    private let makeSound: () -> PortableSoundClock
    private let schedule: Schedule
    private var item: Item?
    private var stop: PlatformObservation?
    private var tickers: [Ticker] = []
    private let ends = PlatformObserverRegistry<() -> Void>()
    private let playbacks = PlatformObserverRegistry<(PlatformPlaybackStatus) -> Void>()
    private var state: UInt64 = 0
    private var seeks: [UInt64: (Bool) -> Void] = [:]
    private var lastSeek: UInt64 = 0
    private var pinned: Double?
    private var duration = Double.infinity
    private var isRunning = false
    public private(set) var isPlaying = false

    public var isMuted = false { didSet { send(.muted, isMuted ? 1 : 0) } }
    public var volume: Float = 1 { didSet { send(.volume, Double(volume)) } }

    public convenience init(surface: PlatformVideoSurface, decoder: PlatformMediaDecoding, pictures: PlatformPictures = Platform.current.pictures) {
        self.init(surface: surface, decoder: decoder, pictures: pictures, makeSound: { PortableSoundClock(audio: Platform.current.audio) }, schedule: PlatformTimer.onMain)
    }

    init(surface: PlatformVideoSurface, decoder: PlatformMediaDecoding, pictures: PlatformPictures, makeSound: @escaping () -> PortableSoundClock, schedule: @escaping Schedule) {
        (self.surface, self.decoder, self.pictures, self.makeSound, self.schedule) = (surface, decoder, pictures, makeSound, schedule)
        state = telegram_sound_queue_open(0, [], 0).object ?? 0
    }

    deinit {
        stop?.cancel()
        tickers.forEach { $0.next?.cancel() }
        item?.movie?.close()
        item?.screen.close()
        if state != 0 { _ = loom_bridge_free(state) }
    }

    public var underlyingPlayer: AnyObject { self }
    public var videoLayer: AnyObject { surface }
    public var isLoaded: Bool { item != nil }

    public var currentTime: Double {
        guard let item else { return 0 }
        return min(PlatformMediaPlaybackRules.time(pinned ?? item.movie?.time ?? 0), duration)
    }

    public func load(_ source: PlatformMediaSource) {
        unload()
        guard let film = MediaFilm(source, decoder.playing, pictures) else { return pause() }
        let item = Item(Screen(surface), film)
        self.item = item
        item.movie = PortableMoviePlayback(film, film.url, item.screen, .main, sound: makeSound()) { [weak self, weak item] event in
            guard let self, let item, self.item === item else { return }
            switch event {
            case let .ready(duration): self.send(.ready, duration)
            case .ended: self.send(.ended)
            case .failed: self.send(.failed)
            }
        }
        send(.load)
    }

    public func setAspectFill(_ fill: Bool) { surface.setAspectFill(fill) }
    public func setVideoComposition(_ composition: PlatformVideoComposition?) { item?.film.show((composition as? PortableMediaComposition)?.rule ?? .plain) }

    public func clear() {
        pause()
        unload()
    }

    public func invalidate() { clear() }

    func loop(_ url: URL, _ range: PlatformMediaRange?) {
        isMuted = true
        load(.url(url))
        send(.loop, range?.start ?? 0, (range?.end ?? .infinity).bitPattern)
    }

    public func play() { send(.play) }
    public func pause() { send(.pause) }
    public func setForwardEndTime(_ seconds: Double?) { send(.end, seconds ?? .infinity) }

    public func seek(to seconds: Double, tolerance: Double, completion: ((Bool) -> Void)?) {
        lastSeek += 1
        seeks[lastSeek] = completion
        send(.seek, seconds, lastSeek)
    }

    public func updateAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) {
        guard let item, !trackVolumes.isEmpty else { return updateVolume(muted ? 0 : 1) }
        item.film.setVolumes(muted: muted, trackVolumes)
        send(.mix, item.film.isSilent ? 0 : 1)
    }

    public func updateVolume(_ volume: Float) {
        item?.film.setVolumes(muted: false, [:])
        send(.mix, Double(volume))
    }

    public func observePeriodicTime(interval: Double, _ handler: @escaping (Double) -> Void) -> PlatformObservation {
        let ticker = Ticker(PlatformMediaPlaybackRules.interval(interval), handler)
        tickers.append(ticker)
        if isRunning { wait(ticker) }
        return PlatformBlockObservation { [weak self, weak ticker] in
            ticker?.next?.cancel()
            self?.tickers.removeAll { $0 === ticker }
        }
    }

    public func observeDidPlayToEnd(_ handler: @escaping () -> Void) -> PlatformObservation { ends.register(handler) }
    public func observePlayback(_ handler: @escaping (PlatformPlaybackStatus) -> Void) -> PlatformObservation { playbacks.register(handler) }

    private func unload() {
        guard let item else { return }
        self.item = nil
        send(.unload)
        item.movie?.close()
        item.screen.close()
    }

    private func send(_ command: Command, _ value: Double = 0, _ id: UInt64 = 0) {
        var input: [UInt8] = []
        for word in [command.rawValue, value.bitPattern, id, (item?.movie?.time ?? 0).bitPattern] { input.append(littleEndian: word) }
        var output = [UInt8](repeating: 0, count: 280)
        guard state != 0, telegram_sound_queue_step(state, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else {
            NSLog("PortableMediaPlayer: Rust %@ failed; the film stops.", String(describing: command))
            (isPlaying, isRunning) = (false, false)
            item?.movie?.pause()
            let waiting = Array(seeks.values)
            seeks = [:]
            DispatchQueue.main.async { waiting.forEach { $0(false) } }
            return
        }
        var answer = TelegramRustReader(output)
        guard let flags = answer.u64(), let time = answer.f64(), let length = answer.f64() else { return }
        (isPlaying, isRunning, pinned, duration) = (flags & 1 != 0, flags & 2 != 0, time.isNaN ? nil : time, length)
        let item = item
        while let effect = answer.u64().flatMap(Effect.init), let value = answer.u64() { apply(effect, value, item) }
    }

    private func apply(_ effect: Effect, _ value: UInt64, _ item: Item?) {
        switch effect {
        case .play:
            item?.movie?.play()
            tickers.forEach(wait)
        case .pause: item?.movie?.pause()
        case .volume: item?.movie?.setVolume(Float(Double(bitPattern: value)))
        case .move:
            item?.movie?.seek(to: Double(bitPattern: value)) { [weak self, weak item] done in
                if let self, let item, self.item === item { self.send(.sought, done ? 1 : 0) }
            }
        case .wake: stop = schedule(Double(bitPattern: value)) { [weak self] in self?.send(.due) }
        case .cancel: stop?.cancel()
        case .report:
            let status: PlatformPlaybackStatus = value == 0 ? .paused : value == 1 ? .playing : .waitingToPlayAtSpecifiedRate
            let listeners = playbacks.all
            if !listeners.isEmpty { DispatchQueue.main.async { [weak self] in self?.playbacks.deliver(listeners) { $0(status) } } }
        case .answer: seeks.removeValue(forKey: value >> 1)?(value & 1 != 0)
        case .refuse: if let completion = seeks.removeValue(forKey: value) { DispatchQueue.main.async { completion(false) } }
        case .tick: if self.item === item { tick() }
        case .end: ends.deliver(ends.all) { if self.item === item { $0() } }
        }
    }

    private func wait(_ ticker: Ticker) {
        ticker.next?.cancel()
        ticker.next = schedule(ticker.interval) { [weak self, weak ticker] in
            guard let self, let ticker, self.isRunning, self.tickers.contains(where: { $0 === ticker }) else { return }
            self.wait(ticker)
            ticker.handler(self.currentTime)
        }
    }

    private func tick() {
        let time = currentTime
        for ticker in tickers where tickers.contains(where: { $0 === ticker }) { ticker.handler(time) }
    }
}
