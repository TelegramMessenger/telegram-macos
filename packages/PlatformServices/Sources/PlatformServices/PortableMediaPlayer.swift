import Foundation

public enum PlatformMoviePlaybackEvent: Equatable {
    case ready(duration: Double)
    case ended
    case failed
}

public protocol PlatformMoviePlayback: AnyObject {
    var time: Double { get }
    func play()
    func pause()
    func seek(to seconds: Double, tolerance: Double, completion: @escaping (Bool) -> Void)
    func setVolume(_ volume: Float)
    func close()
}

public typealias PlatformMoviePlaybackOpener = (URL, PlatformVideoSurface, DispatchQueue, @escaping (PlatformMoviePlaybackEvent) -> Void) -> PlatformMoviePlayback?

public typealias PlatformDecodedPlaybackOpener = (PlatformMediaDecoding, URL, PlatformVideoSurface, DispatchQueue, @escaping (PlatformMoviePlaybackEvent) -> Void) -> PlatformMoviePlayback?

public final class PortableMediaPlayer: PlatformMediaPlayer {
    typealias Opener = (PlatformMediaSource, PlatformVideoSurface, DispatchQueue, @escaping (PlatformMoviePlaybackEvent) -> Void) -> (movie: PlatformMoviePlayback, film: MediaFilm?)?
    typealias Schedule = (Double, @escaping () -> Void) -> PlatformObservation

    private final class Screen: PlatformVideoSurface {
        private let surface: PlatformVideoSurface
        private let lock = NSLock()
        private var isOpen = true

        init(_ surface: PlatformVideoSurface) { self.surface = surface }

        func show(_ frame: PlatformVideoFrame) { lock.withLock { if isOpen { surface.show(frame) } } }
        func clear() { lock.withLock { if isOpen { surface.clear() } } }

        func close() {
            lock.withLock {
                guard isOpen else { return }
                isOpen = false
                surface.clear()
            }
        }
    }

    private struct Seek {
        let seconds: Double
        let tolerance: Double
        let completion: ((Bool) -> Void)?
    }

    private final class Item {
        let screen: Screen
        var movie: PlatformMoviePlayback?
        var film: MediaFilm?
        var duration: Double?
        var hasFailed = false
        var forwardEnd: Double?
        var mix: Float = 1
        var running: Seek?
        var waiting: Seek?
        var rest: Double?

        init(_ screen: Screen) { self.screen = screen }

        var isSeeking: Bool { running != nil || waiting != nil }
        var end: Double? { [duration, forwardEnd].compactMap { $0 }.min() }
    }

    private final class Ticker {
        let interval: Double
        let handler: (Double) -> Void
        var next: PlatformObservation?

        init(_ interval: Double, _ handler: @escaping (Double) -> Void) { (self.interval, self.handler) = (interval, handler) }
    }

    private static let slack = 0.002
    private let surface: PlatformVideoSurface
    private let open: Opener
    private let queue: DispatchQueue
    private let schedule: Schedule
    private var item: Item?
    private var stop: PlatformObservation?
    private var tickers: [Ticker] = []
    private var endHandlers: [(id: UUID, handler: () -> Void)] = []
    private var playbackHandlers: [(id: UUID, handler: (PlatformPlaybackStatus) -> Void)] = []
    private var reportedPlayback = PlatformPlaybackStatus.paused
    public private(set) var isPlaying = false

    public var videoGravity = PlatformSampleGravity.resizeAspectFill { didSet { surface.setAspectFill(videoGravity == .resizeAspectFill) } }
    public var isMuted = false { didSet { sendVolume() } }
    public var volume: Float = 1 { didSet { sendVolume() } }

    public convenience init(surface: PlatformVideoSurface, open: @escaping PlatformMoviePlaybackOpener) {
        self.init(surface: surface, queue: .main, open: open, schedule: Self.schedule)
    }

    public convenience init(surface: PlatformVideoSurface, decoder: PlatformMediaDecoding, pictures: PlatformPictures = Platform.current.pictures,
                            open: @escaping PlatformDecodedPlaybackOpener = PortableMoviePlayback.init) {
        self.init(surface: surface, queue: .main, decoder: decoder, pictures: pictures, open: open, schedule: Self.schedule)
    }

    convenience init(surface: PlatformVideoSurface, queue: DispatchQueue, open: @escaping PlatformMoviePlaybackOpener, schedule: @escaping Schedule) {
        self.init(surface: surface, queue: queue, source: { source, screen, queue, send in
            guard case let .url(url) = source else { return nil }
            return open(url, screen, queue, send).map { ($0, nil) }
        }, schedule: schedule)
    }

    convenience init(surface: PlatformVideoSurface, queue: DispatchQueue, decoder: PlatformMediaDecoding, pictures: PlatformPictures, open: @escaping PlatformDecodedPlaybackOpener, schedule: @escaping Schedule) {
        self.init(surface: surface, queue: queue, source: { source, screen, queue, send in
            guard let film = MediaFilm(source, decoder, pictures) else { return nil }
            return open(film, film.url, screen, queue, send).map { ($0, film) }
        }, schedule: schedule)
    }

    private init(surface: PlatformVideoSurface, queue: DispatchQueue, source: @escaping Opener, schedule: @escaping Schedule) {
        (self.surface, self.queue, open, self.schedule) = (surface, queue, source, schedule)
    }

    private static func schedule(_ delay: Double, _ work: @escaping () -> Void) -> PlatformObservation {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.setEventHandler(handler: work)
        timer.schedule(deadline: .now() + delay, leeway: .milliseconds(1))
        timer.resume()
        return PlatformBlockObservation { timer.cancel() }
    }

    deinit {
        stop?.cancel()
        tickers.forEach { $0.next?.cancel() }
        item?.movie?.close()
        item?.screen.close()
    }

    public var underlyingPlayer: AnyObject { self }
    public var videoLayer: AnyObject { surface }
    public var isLoaded: Bool { item != nil }

    public var currentTime: Double {
        guard let item else { return 0 }
        let time = (item.waiting ?? item.running)?.seconds ?? item.rest ?? item.movie?.time ?? 0
        return time.isFinite ? max(0, time) : 0
    }

    public func load(_ source: PlatformMediaSource) {
        unload()
        let item = Item(Screen(surface))
        self.item = item
        let opened = open(source, item.screen, queue) { [weak self, weak item] event in
            guard let self, let item, self.item === item else { return }
            self.receive(event, item)
        }
        guard let opened else { return clear() }
        (item.movie, item.film) = opened
        sendVolume()
    }

    public func setAspectFill(_ fill: Bool) { videoGravity = fill ? .resizeAspectFill : .resizeAspect }
    public func setVideoComposition(_ composition: PlatformVideoComposition?) { item?.film?.show((composition as? PortableMediaComposition)?.rule ?? .plain) }

    public func clear() {
        pause()
        unload()
    }

    public func play() {
        guard !isPlaying, item?.hasFailed != true else { return }
        if let item, let end = item.end, !item.isSeeking, currentTime >= end - Self.slack { return }
        isPlaying = true
        run()
        reportPlayback()
        tick()
    }

    public func pause() {
        guard isPlaying else { return }
        isPlaying = false
        item?.movie?.pause()
        stop?.cancel()
        reportPlayback()
        tick()
    }

    public func setForwardEndTime(_ seconds: Double?) {
        guard let item else { return }
        item.forwardEnd = seconds.flatMap { $0.isFinite ? max(0, $0) : nil }
        item.rest = nil
        watchTheEnd()
    }

    public func seek(to seconds: Double, tolerance: Double, completion: ((Bool) -> Void)?) {
        guard let item, seconds.isFinite, !item.hasFailed else {
            if let completion { queue.async { completion(false) } }
            return
        }
        let earlier = item.waiting
        item.waiting = Seek(seconds: max(0, seconds), tolerance: max(0, tolerance), completion: completion)
        item.rest = nil
        stop?.cancel()
        if let completion = earlier?.completion { queue.async { completion(false) } }
        reportPlayback()
        startSeek(item)
    }

    public func updateAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) {
        guard let film = item?.film, !trackVolumes.isEmpty else { return updateVolume(muted ? 0 : trackVolumes.values.max() ?? 1) }
        film.setVolumes(muted: muted, trackVolumes)
        item?.mix = film.isSilent ? 0 : 1
        sendVolume()
    }

    public func updateVolume(_ volume: Float) {
        item?.film?.setVolumes(muted: false, [:])
        item?.mix = volume
        sendVolume()
    }

    public func observePeriodicTime(interval: Double, _ handler: @escaping (Double) -> Void) -> PlatformObservation {
        let ticker = Ticker(interval.isFinite ? max(1.0 / 120.0, interval) : 1, handler)
        tickers.append(ticker)
        if isRunning { wait(ticker) }
        return PlatformBlockObservation { [weak self, weak ticker] in
            ticker?.next?.cancel()
            self?.tickers.removeAll { $0 === ticker }
        }
    }

    public func observeDidPlayToEnd(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = UUID()
        endHandlers.append((id, handler))
        return PlatformBlockObservation { [weak self] in self?.endHandlers.removeAll { $0.id == id } }
    }

    public func observePlayback(_ handler: @escaping (PlatformPlaybackStatus) -> Void) -> PlatformObservation {
        let id = UUID()
        playbackHandlers.append((id, handler))
        return PlatformBlockObservation { [weak self] in self?.playbackHandlers.removeAll { $0.id == id } }
    }

    private var isRunning: Bool { isPlaying && item?.duration != nil && item?.isSeeking == false }

    private func unload() {
        stop?.cancel()
        guard let item else { return }
        self.item = nil
        reportPlayback()
        item.movie?.close()
        item.screen.close()
        for completion in [item.running, item.waiting].compactMap({ $0?.completion }) { queue.async { completion(false) } }
    }

    private func receive(_ event: PlatformMoviePlaybackEvent, _ item: Item) {
        switch event {
        case let .ready(duration):
            guard item.duration == nil else { return }
            item.duration = duration.isFinite && duration > 0 ? duration : .infinity
            startSeek(item)
            run()
        case .ended:
            guard isPlaying, !item.isSeeking else { return }
            finish(item, at: item.duration.flatMap { $0.isFinite ? $0 : nil } ?? item.movie?.time ?? 0)
        case .failed:
            let seeks = [item.running, item.waiting].compactMap { $0?.completion }
            (item.running, item.waiting, item.hasFailed) = (nil, nil, true)
            pause()
            seeks.forEach { $0(false) }
        }
    }

    private func startSeek(_ item: Item) {
        guard item.duration != nil, item.running == nil, let seek = item.waiting else { return }
        (item.running, item.waiting) = (seek, nil)
        item.movie?.pause()
        let seconds = min(seek.seconds, item.duration ?? .infinity)
        item.movie?.seek(to: seconds, tolerance: seek.tolerance) { [weak self, weak item] done in
            guard let self, let item, self.item === item, item.running != nil else { return }
            item.running = nil
            let isLast = item.waiting == nil
            self.startSeek(item)
            if isLast { self.run() }
            seek.completion?(done && isLast)
            if isLast, self.item === item { self.tick() }
        }
    }

    private func run() {
        guard isRunning, let item else { return }
        item.rest = nil
        item.movie?.play()
        reportPlayback()
        watchTheEnd()
        tickers.forEach(wait)
    }

    private func reportPlayback() {
        let status: PlatformPlaybackStatus = !isPlaying ? .paused : isRunning ? .playing : .waitingToPlayAtSpecifiedRate
        guard status != reportedPlayback else { return }
        reportedPlayback = status
        guard !playbackHandlers.isEmpty else { return }
        queue.async { [weak self, playbackHandlers] in
            guard let self else { return }
            for (id, handler) in playbackHandlers where self.playbackHandlers.contains(where: { $0.id == id }) { handler(status) }
        }
    }

    private func watchTheEnd() {
        stop?.cancel()
        guard isRunning, let item, let end = item.forwardEnd, end < item.duration ?? .infinity else { return }
        stop = schedule(max(0, end - currentTime)) { [weak self, weak item] in
            guard let self, let item, self.item === item, self.isRunning else { return }
            if end - self.currentTime > Self.slack { self.watchTheEnd() } else { self.finish(item, at: end) }
        }
    }

    private func finish(_ item: Item, at end: Double) {
        item.rest = end
        pause()
        for (id, handler) in endHandlers where self.item === item && endHandlers.contains(where: { $0.id == id }) { handler() }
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

    private func sendVolume() {
        let level = isMuted ? 0 : volume * (item?.mix ?? 1)
        item?.movie?.setVolume(level.isFinite ? min(max(level, 0), 1) : 0)
    }
}

public final class PortableLoopingVideoPlayer: PlatformLoopingVideoPlayer {
    private let player: PortableMediaPlayer
    private let start: Double
    private var end: PlatformObservation?
    private var isPlaying = false

    public convenience init(url: URL, range: PlatformMediaRange?, surface: PlatformVideoSurface, open: @escaping PlatformMoviePlaybackOpener) {
        self.init(url: url, range: range, player: PortableMediaPlayer(surface: surface, open: open))
    }

    public convenience init(url: URL, range: PlatformMediaRange?, surface: PlatformVideoSurface, decoder: PlatformMediaDecoding) {
        self.init(url: url, range: range, player: PortableMediaPlayer(surface: surface, decoder: decoder))
    }

    init(url: URL, range: PlatformMediaRange?, player: PortableMediaPlayer) {
        let range = range.flatMap { $0.start.isFinite && $0.duration.isFinite && $0.duration > 0 ? $0 : nil }
        (self.player, start) = (player, max(0, range?.start ?? 0))
        player.isMuted = true
        player.load(.url(url))
        player.setForwardEndTime(range?.end)
        if start > 0 { player.seek(to: start, tolerance: 0, completion: nil) }
        end = player.observeDidPlayToEnd { [weak self] in self?.again() }
    }

    public var videoLayer: AnyObject { player.videoLayer }

    public func play() {
        guard end != nil else { return }
        isPlaying = true
        player.play()
    }

    public func pause() {
        isPlaying = false
        player.pause()
    }

    public func invalidate() {
        pause()
        end?.cancel()
        end = nil
        player.clear()
    }

    deinit { invalidate() }

    private func again() {
        player.seek(to: start, tolerance: 0, completion: nil)
        if isPlaying { player.play() }
    }
}
