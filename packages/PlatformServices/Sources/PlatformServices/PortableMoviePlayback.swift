import Foundation

public final class PortableMoviePlayback: PlatformMoviePlayback {
    private static let timescale: Int32 = 1_000_000
    private static let slack = 0.001
    private static let longestWait = 0.05
    private static let heldWait = 0.005
    private static let ahead = 3
    private static let tooLate = 0.1, farTooLate = 1.0

    private let decoder: PlatformMediaDecoding
    private let sound: PortableSoundClock
    private let surface: PlatformVideoSurface
    private let queue: DispatchQueue
    private let send: (PlatformMoviePlaybackEvent) -> Void
    private let work = DispatchQueue(label: "media.movie", qos: .userInitiated)
    private let timer: PlatformTimer

    private let lock = NSLock()
    private var isClosed = false
    private var isPlaying = false
    private var isWoken = false
    private var duration = 0.0
    private var level: Float = 1
    private var track: PortableSoundQueue?

    private var pictures: PlatformMediaPictureReader?
    private var voice: PlatformMediaSoundReader?
    private var format: PlatformPCMFormat?
    private var transform = AffineTransform.identity
    private var ready: [PlatformMediaPicture] = []
    private var picturesEnded = false
    private var isBehind = false
    private var isLate = false
    private var catchUpTime: DispatchTime?
    private var written = 0.0
    private var soundEnd: Double?
    private var hasEnded = false
    private var hasFailed = false

    public convenience init(_ decoder: PlatformMediaDecoding, _ url: URL, _ surface: PlatformVideoSurface, _ queue: DispatchQueue,
                            _ send: @escaping (PlatformMoviePlaybackEvent) -> Void) {
        self.init(decoder, url, surface, queue, sound: PortableSoundClock(audio: Platform.current.audio), send)
    }

    init(_ decoder: PlatformMediaDecoding, _ url: URL, _ surface: PlatformVideoSurface, _ queue: DispatchQueue,
         sound: PortableSoundClock, _ send: @escaping (PlatformMoviePlaybackEvent) -> Void) {
        (self.decoder, self.sound, self.surface, self.queue, self.send) = (decoder, sound, surface, queue, send)
        timer = PlatformTimer(queue: work)
        timer.onFire = { [weak self] in self?.step() }
        work.async { [weak self] in self?.open(url) }
    }

    deinit {
        sound.shutdown()
    }

    public var time: Double {
        let end = lock.withLock { duration }
        return min(max(0, sound.seconds), end)
    }

    public func play() {
        _ = surface.isShown
        change(playing: true)
    }

    public func pause() { change(playing: false) }

    public func seek(to seconds: Double, tolerance: Double, completion: @escaping (Bool) -> Void) {
        work.async { [self] in
            let done = move(to: seconds)
            queue.async { completion(done) }
        }
    }

    public func setVolume(_ volume: Float) {
        let track = lock.withLock {
            level = volume
            return self.track
        }
        track?.volume = volume
    }

    public func close() {
        let isFirst = lock.withLock {
            defer { (isClosed, track) = (true, nil) }
            return !isClosed
        }
        guard isFirst else { return }
        sound.shutdown()
        work.async { [self] in
            timer.stop()
            (pictures, voice, ready) = (nil, nil, [])
        }
    }

    private var isOpen: Bool { lock.withLock { !isClosed } }

    private func change(playing: Bool) {
        let isReady = lock.withLock {
            isPlaying = playing
            return !isClosed && duration > 0
        }
        guard isReady else { return }
        sound.setRate(playing ? 1 : 0, atSeconds: nil)
        wake()
    }

    private func wake() {
        let isFirst = lock.withLock {
            defer { isWoken = true }
            return !isWoken && !isClosed
        }
        guard isFirst else { return }
        work.async { [weak self] in
            guard let self else { return }
            self.lock.withLock { self.isWoken = false }
            self.step()
        }
    }

    private func open(_ url: URL) {
        guard isOpen else { return }
        guard let contents = decoder.contents(of: url) else { return fail() }
        if let picture = contents.picture {
            guard let reader = decoder.openPictures(of: url) else { return fail() }
            let matrix = picture.transform
            (pictures, transform) = (reader, AffineTransform(m11: matrix.m11.rounded(), m12: matrix.m12.rounded(), m21: matrix.m21.rounded(), m22: matrix.m22.rounded(), tX: 0, tY: 0))
        }
        if let first = contents.sounds.first, let reader = decoder.openSound(of: url, index: 0) {
            (voice, format) = (reader, PlatformPCMFormat(sampleRate: first.sampleRate, channels: first.channels))
        }
        let length = contents.duration.seconds
        guard pictures != nil || voice != nil, length.isFinite, length > 0 else { return fail() }
        showFirst()
        guard !hasFailed, isOpen else { return }
        addTrack()
        guard !hasFailed, isOpen else { return }
        let playing = lock.withLock {
            duration = length
            return isPlaying
        }
        emit(.ready(duration: length))
        if playing { sound.setRate(1, atSeconds: nil) }
        step()
    }

    private func move(to seconds: Double) -> Bool {
        let (playing, length) = lock.withLock { (isPlaying, duration) }
        guard isOpen, !hasFailed, length > 0, seconds.isFinite,
              let time = PlatformVideoTime(seconds: min(max(0, seconds), length), timescale: Self.timescale) else { return false }
        hasEnded = false
        sound.setRate(playing ? 1 : 0, atSeconds: time.seconds)
        catchUpTime = nil
        if !isBehind || surface.isShown {
            isBehind = false
            guard showPicture(of: time) else { return false }
        }
        if let voice {
            guard voice.seek(to: time) else {
                fail()
                return false
            }
            (written, soundEnd) = (time.seconds, nil)
            lock.withLock { track }?.flush()
            addTrack()
        }
        step()
        return isOpen && !hasFailed
    }

    private func step() {
        let (playing, length) = lock.withLock { (isPlaying, duration) }
        guard isOpen, !hasFailed, length > 0 else { return }
        let isRunning = playing && !hasEnded, isSeen = pictures == nil || !isRunning || surface.isShown
        if !isSeen { fallBehind() }
        if isBehind, isSeen {
            guard isRunning || catchUpTime.map({ $0 <= .now() }) == true else {
                feed()
                return waitToCatchUp()
            }
            catchUp(length)
        }
        if isSeen { present() }
        feed()
        if isSeen {
            repeat {
                fill()
                present()
            } while !lock.withLock({ isPlaying }) && ready.isEmpty && pictures != nil && !picturesEnded && !hasFailed && isOpen
        }
        guard isRunning, !hasFailed else { return timer.stop() }
        if let soundEnd, sound.seconds >= soundEnd - Self.slack { removeTrack() }
        if sound.seconds >= length - Self.slack { return finish(length) }
        let now = sound.seconds, rate = sound.clock.rate
        let due = ready.first?.time.seconds ?? (pictures == nil || picturesEnded || !isSeen ? length : now)
        let wait = rate > 0 ? (min(due, length) - now) / rate : Self.heldWait
        timer.schedule(after: min(max(wait, Self.slack), Self.longestWait))
    }

    private func fallBehind() {
        catchUpTime = nil
        guard !isBehind else { return }
        (isBehind, ready) = (true, [])
        surface.clear()
    }

    private func waitToCatchUp() {
        let time = catchUpTime ?? .now() + Self.longestWait
        catchUpTime = time
        let now = DispatchTime.now().uptimeNanoseconds
        timer.schedule(after: time.uptimeNanoseconds > now ? Double(time.uptimeNanoseconds - now) / 1e9 : 0)
    }

    private func catchUp(_ length: Double) {
        (isBehind, catchUpTime) = (false, nil)
        if let time = PlatformVideoTime(seconds: min(max(0, sound.seconds), length), timescale: Self.timescale) { _ = showPicture(of: time) }
    }

    private func showPicture(of time: PlatformVideoTime) -> Bool {
        guard let pictures else { return true }
        guard pictures.seek(to: time) else {
            fail()
            return false
        }
        showFirst()
        return true
    }

    private func present() {
        let now = sound.seconds + Self.slack
        guard let last = ready.lastIndex(where: { $0.time.seconds <= now }) else { return }
        show(ready[last])
        ready.removeFirst(last + 1)
    }

    private func fill() {
        while ready.count < Self.ahead, let picture = read() {
            ready.append(picture)
            let late = sound.seconds - picture.time.seconds
            isLate = late >= Self.tooLate && (late < Self.farTooLate || !lock.withLock { isPlaying })
            if late >= 0 { break }
        }
    }

    private func showFirst() {
        (ready, picturesEnded, isLate) = ([], false, false)
        if let first = read() { show(first) }
    }

    private func read() -> PlatformMediaPicture? {
        guard let pictures, !picturesEnded, !hasFailed, isOpen else { return nil }
        let now = isLate ? PlatformVideoTime(seconds: sound.seconds, timescale: Self.timescale) : nil
        switch now.map(pictures.read(notBefore:)) ?? pictures.read() {
        case let .next(picture): return picture
        case .ended: picturesEnded = true
        case .failed: fail()
        }
        return nil
    }

    private func show(_ picture: PlatformMediaPicture) {
        guard isOpen else { return }
        let frame = picture.frame
        surface.show(frame.look.turn == .none ? frame.shown(by: transform) ?? frame : frame)
    }

    private func addTrack() {
        guard let format, lock.withLock({ track == nil && !isClosed }) else { return }
        guard let added = sound.addSound(format, muted: false, volume: lock.withLock({ level }),
                                         onRoom: { [weak self] _ in self?.wake() }) else { return fail() }
        let volume = lock.withLock {
            track = added
            return level
        }
        added.volume = volume
    }

    private func removeTrack() {
        let removed = lock.withLock {
            defer { track = nil }
            return track
        }
        if let removed { sound.removeSound(removed) }
    }

    private func feed() {
        guard let voice, let format, let track = lock.withLock({ track }) else { return }
        if track.hasFailed { removeTrack(); return fail() }
        while soundEnd == nil, track.hasRoom, isOpen {
            switch voice.read() {
            case let .next(part):
                track.append(Data(MediaSoundMix.bytes(part.samples)), at: part.time.seconds)
                written = part.time.seconds + Double(part.samples.count / format.channels) / Double(format.sampleRate)
            case .ended: soundEnd = written
            case .failed: return fail()
            }
        }
    }

    private func finish(_ length: Double) {
        hasEnded = true
        lock.withLock { isPlaying = false }
        sound.setRate(0, atSeconds: length)
        if isBehind { waitToCatchUp() } else { timer.stop() }
        emit(.ended)
    }

    private func fail() {
        guard !hasFailed else { return }
        hasFailed = true
        lock.withLock { isPlaying = false }
        sound.setRate(0, atSeconds: nil)
        timer.stop()
        emit(.failed)
    }

    private func emit(_ event: PlatformMoviePlaybackEvent) {
        queue.async { [weak self] in
            guard let self, self.isOpen else { return }
            self.send(event)
        }
    }
}
