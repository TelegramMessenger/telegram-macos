import FeatureNavigation
import Foundation
import LoomCore
import LoomUI
import LottiePlayer
import OnDeviceSpeech
import PlatformServices
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import VideoMessageRules

public typealias VideoCameraRecordingStatus = VideoRecordingStatus<LoomPixelImage>

func roundVideoDecoration(before deadline: Date) -> PlatformVideoMessageDecoration? {
    guard let watermark = TelegramVectorIcons.named("RoundVideoCorner")?.cgImage,
          let data = LoomAssets.data("PlaneLogoPlain"),
          let animation = LottieRemoteHooks.makeRenderer(data, maximumOutputSize: 5 * 1024 * 1024) else { return nil }
    let side = 68, count = 27
    var strip: [UInt8] = []
    strip.reserveCapacity(side * side * 4 * count)
    for index in 0 ..< count {
        let remaining = deadline.timeIntervalSinceNow
        var frame = [UInt8](repeating: 0, count: side * side * 4)
        guard remaining > 0, animation.renderFrameWaiting(with: Int32(index * 2), pixels: &frame, width: Int32(side), height: Int32(side), bytesPerRow: Int32(side * 4), timeout: remaining) else { return nil }
        for blue in stride(from: 0, to: frame.count, by: 4) { frame.swapAt(blue, blue + 2) }
        strip += frame
    }
    return PlatformImage(width: side, height: side * count, pixels: PlatformPixels(premultipliedRGBA: Data(strip))).map {
        PlatformVideoMessageDecoration(watermark: PlatformImage(watermark), planeFrames: $0, planeFrameCount: count)
    }
}

func joinedVideo(_ paths: [String], range: Range<Double>?, to path: String) -> Signal<VideoMessageMachine.Take?, NoError> {
    Signal { subscriber in
        let export = Platform.current.videoMessageMovies?.join(paths, range: range, to: path) { seconds in
            subscriber.putNext(seconds.map { VideoMessageMachine.Take(path: path, seconds: $0) })
            subscriber.putCompletion()
        }
        if export == nil {
            subscriber.putNext(nil)
            subscriber.putCompletion()
        }
        return ActionDisposable { export?.cancel() }
    }
}

public final class VideoRecorderPipeline {
    static let queue = Queue(name: "org.telegram.InstantVideoQueue")
    public static let videoMessageMaxDuration = VideoMessageMachine.limit

    public let statePromise = ValuePromise<VideoCameraRecordingStatus>(.idle, ignoreRepeated: true)
    public let powerAndDuration = Promise<(Float, Double)>()
    public var pausedInfo: Signal<ChatRecordingPreviewData?, NoError> {
        statePromise.get() |> map { if case let .paused(info) = $0 { return info } else { return nil } } |> distinctUntilChanged
    }

    public var encodedSide: Int { capture?.side ?? 0 }
    public var preview: AnyObject? { capture?.preview }

    private var machine: VideoMessageMachine
    private var capture: PlatformVideoMessageCapture?
    public private(set) var thumbnail: LoomPixelImage?
    private(set) var liveUploading: PreUploadManager?
    private var trimmed: ((Bool) -> Void)?, taken: (([VideoMessageMachine.Take]) -> Void)?
    private var restored: (() -> Void)?
    var notStored: (_ seconds: Double?, _ isSent: Bool) -> Void = { _, _ in }
    private let joining = MetaDisposable()

    public convenience init(path: String, config: VideoMessageConfig, liveUploading: PreUploadManager?) {
        let decoration = Atomic<PlatformVideoMessageDecoration?>(value: nil), deadline = Date(timeIntervalSinceNow: 1.5)
        Queue(name: "org.telegram.InstantVideoDecoration", qos: .userInitiated).async { _ = decoration.swap(roundVideoDecoration(before: deadline)) }
        self.init(path: path, liveUploading: liveUploading) { queue, notify in
            Platform.current.videoMessageMovies?.capture(videoKilobits: config.videoBitrate, audioKilobits: config.audioBitrate, on: queue, decoration: { decoration.with { $0 } }, notify: notify)
        }
    }

    init(path: String, liveUploading: PreUploadManager?, open: (DispatchQueue, @escaping (PlatformVideoMessageEvent) -> Void) -> PlatformVideoMessageCapture?) {
        (machine, self.liveUploading) = (VideoMessageMachine(path: path), liveUploading)
        capture = open(Self.queue.queue) { [weak self] in self?.receive($0) }
    }

    deinit {
        joining.dispose()
        let (capture, files, sent) = (capture, machine.files, machine.phase == .finished ? machine.result?.path : nil)
        Self.queue.async { capture?.stop() }
        Self.queue.sync { files.filter { $0 != sent }.forEach(removeFile(at:)) }
    }

    public func start() { send(.start) }
    public func pause() { send(.pause) }

    func restore(_ movies: [Data], seconds: [Double], then done: @escaping () -> Void) {
        Self.queue.async {
            guard self.machine.phase == .idle else { return }
            let paths = self.machine.files + movies.dropFirst().map { _ in temporaryMediaPath("video_message_part", "mp4") }
            guard !movies.isEmpty, movies.count == seconds.count, seconds.allSatisfy({ $0 > 0 && $0 < Double(Int.max) }),
                  zip(movies, paths).allSatisfy({ !$0.isEmpty && (try? $0.write(to: URL(fileURLWithPath: $1))) != nil }) else {
                paths.forEach(removeFile(at:))
                return self.handle(.failure)
            }
            self.restored = done
            self.handle(.restore(zip(paths, seconds).map { .init(path: $0, seconds: $1) }))
        }
    }

    func take(_ reply: @escaping ([VideoMessageMachine.Take]) -> Void) {
        Self.queue.async {
            guard self.restored == nil, ![.stopped, .failed].contains(self.machine.phase) else { return reply([]) }
            self.taken = reply
            self.handle(.pause)
        }
    }

    public func resume() { send(.resume(path: temporaryMediaPath("video_message_part", "mp4"))) }
    public func stop() { send(.stop) }
    public func dispose() { send(.cancel) }
    public func stopCapture() { send(.deviceLost) }

    public func applyTrim(_ range: Range<Double>) -> Signal<Bool, NoError> {
        Signal { subscriber in
            Self.queue.async {
                self.finishTrim(false)
                self.trimmed = { subscriber.putNext($0); subscriber.putCompletion() }
                self.handle(.trim(range, path: temporaryMediaPath("video_message_part", "mp4")))
                if !self.machine.isTrimming { self.finishTrim(false) }
            }
            return ActionDisposable { [weak self] in
                Self.queue.async { if let self, self.machine.isTrimming { self.joining.set(nil) } }
            }
        }
    }

    private func send(_ event: VideoMessageMachine.Event) { Self.queue.async { self.handle(event) } }

    private func receive(_ event: PlatformVideoMessageEvent) {
        switch event {
        case .ready: handle(.ready)
        case .prepared: handle(.prepared)
        case let .ended(seconds): handle(.ended(seconds: seconds))
        case let .failed(reason): handle(reason == .deviceRemoved ? .deviceLost : .failure, reason)
        case let .thumbnail(image):
            thumbnail = image.cgImage
            if let thumbnail { statePromise.set(.madeThumbnail(thumbnail)) }
        case let .level(level, seconds):
            liveUploading?.fileDidChangedSize(false)
            let segment = seconds.isFinite ? seconds : 0
            powerAndDuration.set(.single((level, machine.completed + segment)))
            handle(.elapsed(segment))
        }
    }

    private func finishTrim(_ applied: Bool) {
        let reply = trimmed
        trimmed = nil
        reply?(applied)
    }

    private func handle(_ event: VideoMessageMachine.Event, _ failure: PlatformCameraFailure = .unavailable) {
        let effects = machine.handle(event)
        for effect in effects {
            switch effect {
            case .openCapture:
                if let capture { capture.start() } else { handle(.failure) }
            case .closeCapture: capture?.stop()
            case let .begin(path): capture?.begin(path)
            case .end: capture?.end()
            case let .join(id, paths, range, path):
                if taken != nil { continue }
                joining.set((joinedVideo(paths, range: range, to: path) |> deliverOn(Self.queue)).start(next: { [weak self] take in
                    self?.handle(.joined(id, take))
                    if range != nil { self?.finishTrim(take != nil) }
                }))
            case .abandonJoin:
                joining.set(nil)
                finishTrim(false)
            case let .remove(paths): paths.forEach(removeFile(at:))
            case let .publish(phase): publish(phase, failure)
            case let .notStored(seconds, isSent): notStored(seconds, isSent)
            }
        }
        if !machine.isOriginalTake { liveUploading = nil }
        guard !machine.isEnding, let taken else { return }
        self.taken = nil
        taken(machine.completed < VideoMessageMachine.shortest ? [] : machine.result.map { [$0] } ?? machine.segments)
        guard machine.phase != .finished else { return }
        handle(.cancel)
        machine.files.forEach(removeFile(at:))
    }

    private func publish(_ phase: VideoMessageMachine.Phase, _ failure: PlatformCameraFailure) {
        switch phase {
        case .idle, .pausing: break
        case .starting: statePromise.set(.startingRecording)
        case .recording: statePromise.set(.recording)
        case .paused:
            guard let take = machine.result else { return }
            powerAndDuration.set(.single((0, take.seconds)))
            statePromise.set(.paused(info: ChatRecordingPreviewData(path: take.path, duration: take.seconds, waveform: nil, thumb: thumbnail)))
        case .stopping: statePromise.set(.stoppingRecording)
        case .finished:
            guard let take = machine.result else { return }
            if machine.isOriginalTake { liveUploading?.fileDidChangedSize(true) }
            statePromise.set(.finishRecording(path: take.path, duration: Int(take.seconds.rounded(.up)), id: machine.isOriginalTake ? liveUploading?.id : nil, thumb: thumbnail))
        case .stopped: statePromise.set(.stopped(thumb: thumbnail))
        case .failed: statePromise.set(.failed(failure))
        }
        if phase == .paused || phase == .finished || phase == .stopped { restored?(); restored = nil }
    }
}
