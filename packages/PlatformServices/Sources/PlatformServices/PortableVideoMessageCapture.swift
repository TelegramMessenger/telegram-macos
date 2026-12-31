import Foundation

final class PortableVideoMessageCapture: PlatformVideoMessageCapture {
    struct Source {
        let layer: PlatformVideoSurface
        let devices: PlatformCaptureDevices
        let permissions: PlatformCapturePermissions
        let makeSession: (String) -> PlatformCameraSession?
        let makeWriter: (URL, PlatformMovieFormat) -> PlatformMovieWriter?
    }

    let side: Int
    var preview: AnyObject { source.layer }
    private let source: Source
    private let mirror: MirroredVideoSurface
    private let kilobits: (video: Int, audio: Int)
    private let queue: DispatchQueue
    private let decoration: () -> PlatformVideoMessageDecoration?
    private let notify: (PlatformVideoMessageEvent) -> Void
    private let feed: PortableCameraFeed
    private var session: PlatformCameraSession?
    private var renderer: PortableVideoMessageRenderer?
    private var soundRate: Int?
    private var take: PortableMovieTake?
    private var firstFrame: Int64?
    private var warmUp = 10
    private var state = (isReady: false, isWriting: false, isStopped: false, hasThumbnail: false)

    init(_ source: Source, side: Int = 300, kilobits: (video: Int, audio: Int), queue: DispatchQueue, now: @escaping () -> Int64 = { Int64(clamping: DispatchTime.now().uptimeNanoseconds) },
         decoration: @escaping () -> PlatformVideoMessageDecoration?, notify: @escaping (PlatformVideoMessageEvent) -> Void) {
        (self.source, self.side, self.kilobits, self.queue, self.decoration, self.notify) = (source, side, kilobits, queue, decoration, notify)
        mirror = MirroredVideoSurface(source.layer)
        feed = PortableCameraFeed(devices: source.devices, now: now)
    }

    deinit { stop() }

    func start() {
        guard session == nil, !state.isStopped else { return }
        guard source.permissions.status(of: .video) != .denied, source.permissions.status(of: .audio) != .denied else { return fail(.permissionDenied) }
        let cameras = source.devices.cameras(includingMuxed: false).filter { $0.isConnected && !$0.isSuspended }, usual = source.devices.defaultCamera?.uniqueID
        guard let camera = cameras.first(where: { $0.uniqueID == usual }) ?? cameras.first, let session = source.makeSession(camera.uniqueID) else { return fail(cameras.isEmpty ? .noCamera : .unavailable) }
        feed.connect(on: queue, hearsSound: true) { [weak self] event in self?.receive(event) }
        feed.addSound()
        feed.start()
        guard feed.soundRate != nil, !state.isStopped else {
            feed.connect(on: queue, hearsSound: false) { _ in }
            feed.stop()
            session.stop()
            return fail(source.devices.microphones.isEmpty ? .noMicrophone : .unavailable)
        }
        self.session = session
        session.start(preview: mirror) { [feed] event in
            switch event {
            case let .frame(frame, _): feed.show(frame)
            case .failed: feed.stop()
            }
        }
    }

    func begin(_ path: String) {
        guard let renderer, let soundRate, take == nil, !state.isStopped else { return }
        let url = URL(fileURLWithPath: path), format = PlatformMovieFormat(width: side, height: side, look: renderer.look, soundRate: soundRate, videoKilobits: kilobits.video, audioKilobits: kilobits.audio)
        try? FileManager.default.removeItem(at: url)
        guard let take = PortableMovieTake(url, format: format, makeWriter: source.makeWriter) else { return fail(.unavailable) }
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
        take.finish(at: take.end, on: queue) { [weak self] seconds in
            self?.close(take, seconds.map { .ended(seconds: $0) } ?? .failed(.unavailable))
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

    private func close(_ take: PortableMovieTake, _ event: PlatformVideoMessageEvent) {
        guard self.take === take else { return }
        self.take = nil
        notify(event)
    }

    private func lose(_ take: PortableMovieTake) {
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
        guard !state.isStopped, session != nil else { return }
        switch event {
        case let .frame(frame, time):
            guard warmUp == 0 else { return warmUp -= 1 }
            if renderer == nil {
                renderer = PortableVideoMessageRenderer(frame, side: side, decoration: decoration())
                guard renderer != nil else { return notify(.failed(.unavailable)) }
                getReady()
            } else if state.isWriting, let take {
                if !take.append(at: time, frame: { render(frame, at: time) }) { lose(take) }
            }
        case let .sound(bytes, time):
            guard warmUp == 0 else { return warmUp -= 1 }
            soundRate = soundRate ?? feed.soundRate
            guard state.isWriting, let take else { return getReady() }
            if !take.append(sound: bytes, at: time, limit: .max) { return lose(take) }
            notify(.level(Self.level(bytes), seconds: take.soundSeconds))
        case .silent, .ended: notify(.failed(renderer == nil ? .unavailable : .deviceRemoved))
        }
    }

    private func getReady() {
        guard !state.isReady, renderer != nil, soundRate != nil else { return }
        state.isReady = true
        notify(.ready)
    }

    private func render(_ frame: PlatformVideoFrame, at time: Int64) -> PlatformVideoFrame? {
        let first = firstFrame ?? time
        guard let picture = renderer?.render(frame, decorationFrame: Int(max(0, time - first) / 33_333_333)) else {
            feed.stop()
            return nil
        }
        firstFrame = first
        if !state.hasThumbnail, let image = picture.image {
            state.hasThumbnail = true
            notify(.thumbnail(image))
        }
        return picture
    }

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
