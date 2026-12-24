import CLoomHost
import Foundation
import LoomCore
import MediaPlayback
import PlatformServices

final class ClientFilm {
    private static let loopBytes = 12 << 20
    private static let aheadBytes = 6 << 20

    let session: PlaybackSession
    private let loops: Bool
    private let surface = ClientVideoSurface()
    private var frames: [PlaybackFrame] = []
    private var kept: [PlaybackFrame]? = []
    private var isWhole = false
    private var shown: Int64?
    private var next: Int64 = 0
    private var length: Int64 = 0
    private var loop: Int64 = 0
    private var isAsking = false
    private var isEnded = false
    private var generation = 0
    private(set) var hasFailed = false
    private var origin = ClientPictures.now
    var used = ClientPictures.now

    init(_ session: PlaybackSession, loops: Bool) {
        (self.session, self.loops) = (session, loops)
        guard loops else { return }
        session.open { [weak self] info in
            guard let self else { return }
            self.hasFailed = info?.hasPicture != true
            loom_host_redraw()
        }
    }

    deinit { session.close() }

    func rewind(to position: Int64) {
        generation += 1
        (frames, shown, next, isEnded, isAsking) = ([], nil, position, false, false)
    }

    func draw(_ canvas: Canvas, _ rect: CGRect, _ radii: Radii, at position: Int64? = nil, tint: Ink? = nil) -> Bool {
        used = ClientPictures.now
        guard let info = session.info, info.hasPicture, !hasFailed else { return false }
        var time = position ?? Int64((used - origin) * 1_000_000)
        if isWhole {
            time %= max(1, length)
        } else {
            frames.removeFirst(max(0, (frames.lastIndex { $0.start <= time } ?? 0)))
            if !loops, time > next + 1_000_000 { next = time }
        }
        fill(info)
        if let index = frames.lastIndex(where: { $0.start <= time }) ?? (shown == nil ? frames.indices.first : nil) {
            if shown != frames[index].start {
                surface.show(info, frames[index].pixels)
                shown = frames[index].start
            }
            let later = index + 1 < frames.count ? frames[index + 1].start : isWhole ? length : nil
            if let later { loom_host_wake(Double(max(1000, later - time)) / 1_000_000) }
        }
        return shown != nil && surface.draw(canvas, rect, radii, tint: tint)
    }

    private func fill(_ info: PlaybackInfo) {
        let ahead = min(24, max(3, Self.aheadBytes / info.frameBytes))
        guard !isAsking, !isWhole, !isEnded, frames.count <= ahead / 2 else { return }
        isAsking = true
        let generation = generation
        session.frames(from: next, count: ahead) { [weak self] batch in
            guard let self, self.generation == generation else { return }
            self.isAsking = false
            guard let batch, batch.ended || !batch.frames.isEmpty else {
                self.hasFailed = self.loops || self.frames.isEmpty
                return loom_host_redraw()
            }
            self.take(batch.frames, ended: batch.ended, info)
            loom_host_redraw()
        }
    }

    private func take(_ batch: [PlaybackFrame], ended: Bool, _ info: PlaybackInfo) {
        let base = loop * length
        if loops, frames.count < 2, let first = batch.first {
            let now = ClientPictures.now
            if now - origin > Double(base + first.start) / 1_000_000 { origin = now - Double(base + first.start) / 1_000_000 }
        }
        frames += batch.map { PlaybackFrame(start: base + $0.start, pixels: $0.pixels) }
        if let last = batch.last { next = last.start + 1 }
        guard loops else { return isEnded = ended }
        if let collected = kept {
            let all = collected + batch
            kept = all.count * info.frameBytes > Self.loopBytes ? nil : all
        }
        guard ended else { return }
        length = max(info.duration, next)
        if let whole = kept, !whole.isEmpty {
            (frames, isWhole, kept) = (whole, true, nil)
            session.close()
        }
        kept = nil
        next = 0
        loop += 1
    }
}

final class ClientVideoSurface: PlatformVideoSurface {
    private let image = ClientImage()
    private let lock = NSLock()
    private var waiting: PlatformVideoFrame?
    private var isCleared = true

    func show(_ frame: PlatformVideoFrame) {
        let isFirst = lock.withLock {
            defer { (waiting, isCleared) = (frame, false) }
            return waiting == nil
        }
        if isFirst { redraw() }
    }

    func clear() {
        lock.withLock { (waiting, isCleared) = (nil, true) }
        redraw()
    }

    private func redraw() {
        if Thread.isMainThread { loom_host_redraw() } else { DispatchQueue.main.async { loom_host_redraw() } }
    }

    fileprivate func show(_ info: PlaybackInfo, _ pixels: [UInt8]) {
        guard let look = info.look else {
            lock.withLock { (waiting, isCleared) = (nil, false) }
            return image.show(info.width, info.height, pixels)
        }
        if let frame = PlatformVideoFrame(width: info.width, height: info.height, look: look, planes: pixels) { show(frame) }
    }

    func draw(_ canvas: Canvas, _ rect: CGRect, _ radii: Radii, _ placement: LoomImagePlacement = .stretch, tint: Ink? = nil) -> Bool {
        let (frame, isCleared) = lock.withLock {
            defer { waiting = nil }
            return (waiting, self.isCleared)
        }
        if let frame { image.show(frame) }
        guard !isCleared, image.bytes > 0 else { return false }
        image.draw(canvas, rect, radii, picture: placement.rect(of: image.size, in: rect), tint: tint)
        return true
    }
}

final class ClientFilms {
    private static let limit = 16

    private var films: [String: ClientFilm] = [:]
    private var broken = Set<String>()
    private var timer: ClientTimer?

    func draw(_ key: String, _ canvas: Canvas, _ rect: CGRect, _ radii: Radii, tint: Ink?, open: () -> PlaybackSession?) -> Bool {
        if films[key] == nil {
            guard films.count < Self.limit, !broken.contains(key), let session = open() else { return false }
            films[key] = ClientFilm(session, loops: true)
            if timer == nil { timer = ClientTimer(1, repeats: true) { [weak self] in self?.sweep() } }
        }
        guard let film = films[key] else { return false }
        if film.hasFailed {
            broken.insert(key)
            Log.warn("cannot play \(key)")
            films[key] = nil
            return false
        }
        return film.draw(canvas, rect, radii, tint: tint)
    }

    private func sweep() {
        let past = ClientPictures.now - 1
        films = films.filter { $0.value.used > past }
        if films.isEmpty { timer = nil }
    }
}
