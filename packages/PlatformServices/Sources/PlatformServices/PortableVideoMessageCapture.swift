import Foundation

final class PortableVideoMessageCapture: PlatformVideoMessageCapture {
    struct Source {
        let layer: PlatformVideoSurface
        let devices: PlatformCaptureDevices
        let permissions: PlatformCapturePermissions
        let makeSession: (String) -> PlatformCameraSession?
        let makeWriter: (URL, PlatformMovieFormat) -> PlatformMovieWriter?
    }

    private final class Mirror: PlatformVideoSurface {
        private let layer: PlatformVideoSurface

        init(_ layer: PlatformVideoSurface) { self.layer = layer }

        func show(_ frame: PlatformVideoFrame) { frame.mirrored.map(layer.show) }
        func clear() { layer.clear() }
    }

    private final class Take {
        let url: URL
        let writer: PlatformMovieWriter
        var sound: PortableMovieSound
        var startedAt: Int64?
        var lastFrame: Int64 = 0
        var frameLength: Int64 = 33_333_333

        init(url: URL, writer: PlatformMovieWriter, soundRate: Int) { (self.url, self.writer, sound) = (url, writer, PortableMovieSound(rate: soundRate)) }

        func discard() {
            writer.cancel()
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static let longestFrame: Int64 = 100_000_000
    let side: Int
    var preview: AnyObject { source.layer }
    private let source: Source
    private let mirror: Mirror
    private let kilobits: (video: Int, audio: Int)
    private let queue: DispatchQueue
    private let decoration: () -> PlatformVideoMessageDecoration?
    private let notify: (PlatformVideoMessageEvent) -> Void
    private let feed: PortableCameraFeed
    private var session: PlatformCameraSession?
    private var renderer: PortableVideoMessageRenderer?
    private var soundRate: Int?
    private var take: Take?
    private var firstFrame: Int64?
    private var warmUp = 10
    private var state = (isReady: false, isWriting: false, isStopped: false, hasThumbnail: false)

    init(_ source: Source, side: Int = 300, kilobits: (video: Int, audio: Int), queue: DispatchQueue, now: @escaping () -> Int64 = { Int64(clamping: DispatchTime.now().uptimeNanoseconds) },
         decoration: @escaping () -> PlatformVideoMessageDecoration?, notify: @escaping (PlatformVideoMessageEvent) -> Void) {
        (self.source, self.side, self.kilobits, self.queue, self.decoration, self.notify) = (source, side, kilobits, queue, decoration, notify)
        mirror = Mirror(source.layer)
        feed = PortableCameraFeed(devices: source.devices, now: now)
    }

    deinit { stop() }

    func start() {
        guard session == nil, !state.isStopped else { return }
        guard source.permissions.status(of: .video) != .denied, source.permissions.status(of: .audio) != .denied else { return fail(.permissionDenied) }
        let cameras = source.devices.cameras(includingMuxed: false).filter { $0.isConnected && !$0.isSuspended }, usual = source.devices.defaultCamera?.uniqueID
        guard let camera = cameras.first(where: { $0.uniqueID == usual }) ?? cameras.first, let session = source.makeSession(camera.uniqueID) else { return fail(.unavailable) }
        self.session = session
        feed.connect(on: queue, hearsSound: true) { [weak self] event in self?.receive(event) }
        feed.addSound()
        feed.start()
        guard feed.soundRate != nil else { return fail(.unavailable) }
        session.start(preview: mirror) { [weak self, feed] event in
            switch event {
            case let .frame(frame, _): feed.show(frame)
            case let .failed(reason): self?.fail(reason)
            }
        }
    }

    func begin(_ path: String) {
        guard let renderer, let soundRate, take == nil, !state.isStopped else { return }
        let url = URL(fileURLWithPath: path), format = PlatformMovieFormat(width: side, height: side, look: renderer.look, soundRate: soundRate, videoKilobits: kilobits.video, audioKilobits: kilobits.audio)
        try? FileManager.default.removeItem(at: url)
        guard let writer = source.makeWriter(url, format) else { return fail(.unavailable) }
        let take = Take(url: url, writer: writer, soundRate: soundRate)
        (self.take, state.isWriting) = (take, true)
        queue.async { [weak self] in
            guard let self, self.take === take else { return }
            self.notify(.prepared)
        }
    }

    func end() {
        guard let take, state.isWriting else { return }
        state.isWriting = false
        guard take.startedAt != nil else {
            take.discard()
            queue.async { [weak self] in self?.close(take, .ended(seconds: 0)) }
            return
        }
        let last = max(take.lastFrame + take.frameLength, take.sound.end)
        guard take.sound.fill(until: last, to: take.writer), let end = Self.stamp(last) else { return lose(take) }
        take.writer.finish(at: end) { [weak self, queue] done in
            queue.async {
                if !done { try? FileManager.default.removeItem(at: take.url) }
                self?.close(take, done ? .ended(seconds: end.seconds) : .failed(.unavailable))
            }
        }
    }

    func stop() {
        guard !state.isStopped else { return }
        state.isStopped = true
        if state.isWriting {
            state.isWriting = false
            take?.discard()
            take = nil
        }
        session?.stop()
        feed.stop()
    }

    private func close(_ take: Take, _ event: PlatformVideoMessageEvent) {
        guard self.take === take else { return }
        self.take = nil
        notify(event)
    }

    private func lose(_ take: Take) {
        state.isWriting = false
        take.discard()
        close(take, .failed(.unavailable))
    }

    private func fail(_ reason: PlatformCameraFailure) {
        queue.async { [weak self] in
            guard let self, !self.state.isStopped else { return }
            self.notify(.failed(reason))
        }
    }

    private func receive(_ event: PortableCameraFeed.Event) {
        guard !state.isStopped else { return }
        switch event {
        case let .frame(frame, time):
            guard warmUp == 0 else { return warmUp -= 1 }
            if renderer == nil {
                renderer = PortableVideoMessageRenderer(frame, side: side, decoration: decoration())
                guard renderer != nil else { return notify(.failed(.unavailable)) }
                getReady()
            } else if state.isWriting, let take {
                record(frame, at: time, in: take)
            }
        case let .sound(bytes, time):
            guard warmUp == 0 else { return warmUp -= 1 }
            soundRate = soundRate ?? feed.soundRate
            guard state.isWriting, let take else { return getReady() }
            if let start = take.startedAt, !take.sound.add(bytes, until: time - start, limit: .max, to: take.writer) { return lose(take) }
            notify(.level(Self.level(bytes), seconds: take.sound.seconds))
        case .silent: notify(.failed(.deviceRemoved))
        case .ended: break
        }
    }

    private func getReady() {
        guard !state.isReady, renderer != nil, soundRate != nil else { return }
        state.isReady = true
        notify(.ready)
    }

    private func record(_ frame: PlatformVideoFrame, at time: Int64, in take: Take) {
        let first = firstFrame ?? time, elapsed = time - (take.startedAt ?? time)
        guard take.startedAt == nil || elapsed > take.lastFrame, let stamp = Self.stamp(elapsed),
              let picture = renderer?.render(frame, decorationFrame: Int(max(0, time - first) / 33_333_333)) else { return }
        firstFrame = first
        if !state.hasThumbnail, let image = VideoColors.image(picture) {
            state.hasThumbnail = true
            notify(.thumbnail(image))
        }
        switch take.writer.append(picture, at: stamp) {
        case .written:
            if take.startedAt == nil { take.startedAt = time } else { (take.frameLength, take.lastFrame) = (min(elapsed - take.lastFrame, Self.longestFrame), elapsed) }
            if !take.sound.fill(until: elapsed - PortableMovieSound.longestDelay, to: take.writer) { lose(take) }
        case .skipped: break
        case .failed: lose(take)
        }
    }

    private static func stamp(_ nanoseconds: Int64) -> PlatformVideoTime? { PlatformVideoTime(ticks: nanoseconds, timescale: 1_000_000_000) }

    private static func level(_ bytes: [UInt8]) -> Float {
        let count = bytes.count / 2
        guard count > 0 else { return 0 }
        let power = (0 ..< count).reduce(0.0) { sum, index in
            let sample = Double(Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8)) / 32_768
            return sum + sample * sample
        } / Double(count)
        return Float(min(1, max(0, (10 * log10(max(power, 1e-12)) + 60) / 60)))
    }
}
