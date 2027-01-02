import Foundation
import LoomApp
import LoomUI
import LottiePlayer
import OnDeviceSpeech
import PlatformServices
import SwiftSignalKit
import TelegramRust
import TelegramTheme
import TelegramUtils

public typealias VideoCameraRecordingStatus = VideoRecordingStatus<LoomPixelImage>
typealias VideoTake = (path: String, seconds: Double)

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

func joinedVideo(_ paths: [String], range: Range<Double>?, to path: String) -> Signal<VideoTake?, NoError> {
    Signal { subscriber in
        let export = Platform.current.videoMessageMovies?.join(paths, range: range, to: path) { seconds in
            subscriber.putNext(seconds.map { (path, $0) })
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
    public static let videoMessageMaxDuration = 60.0

    public let statePromise = ValuePromise<VideoCameraRecordingStatus>(.idle, ignoreRepeated: true)
    public let powerAndDuration = Promise<(Float, Double)>()
    public var pausedInfo: Signal<ChatRecordingPreviewData?, NoError> {
        statePromise.get() |> map { if case let .paused(info) = $0 { return info } else { return nil } } |> distinctUntilChanged
    }

    public var encodedSide: Int { capture?.side ?? 0 }
    public var preview: AnyObject? { capture?.preview }

    private let machine: UInt64
    private var phase: UInt8 = 0, flags: UInt8 = 1, completed = 0.0, result: VideoTake?
    private var isOriginalTake: Bool { flags & 1 != 0 }
    private var isEnding: Bool { flags & 2 != 0 }
    private var isTrimming: Bool { flags & 4 != 0 }
    private var capture: PlatformVideoMessageCapture?
    public private(set) var thumbnail: LoomPixelImage?
    private(set) var liveUploading: PreUploadManager?
    private var trimmed: ((Bool) -> Void)?, taken: (([VideoTake]) -> Void)?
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
        let pathBytes = Array(path.utf8)
        self.machine = telegram_video_message(0, pathBytes, pathBytes.count).object ?? 0
        self.liveUploading = liveUploading
        capture = open(Self.queue.queue) { [weak self] in self?.receive($0) }
    }

    deinit {
        joining.dispose()
        let (capture, files) = (capture, Self.strings(machine, 15))
        _ = loom_bridge_free(machine)
        Self.queue.async { capture?.stop() }
        Self.queue.sync { files.forEach(removeFile(at:)) }
    }

    public func start() { send(0) }
    public func pause() { send(7) }

    func restore(_ movies: [Data], seconds: [Double], then done: @escaping () -> Void) {
        Self.queue.async {
            guard self.phase == 0 else { return }
            let paths = Self.strings(self.machine, 14) + movies.dropFirst().map { _ in temporaryMediaPath("video_message_part", "mp4") }
            guard !movies.isEmpty, movies.count == seconds.count, seconds.allSatisfy({ $0 > 0 && $0 < Double(Int.max) }),
                  zip(movies, paths).allSatisfy({ !$0.isEmpty && (try? $0.write(to: URL(fileURLWithPath: $1))) != nil }) else {
                paths.forEach(removeFile(at:))
                return self.step(13)
            }
            self.restored = done
            self.step(1) { input in
                input.append(littleEndian: UInt32(paths.count))
                for (path, duration) in zip(paths, seconds) {
                    input.append(counted: path.utf8)
                    input.append(littleEndian: duration.bitPattern)
                }
            }
        }
    }

    func take(_ reply: @escaping ([VideoTake]) -> Void) {
        Self.queue.async {
            guard self.restored == nil, self.phase != 7, self.phase != 8 else { return reply([]) }
            self.taken = reply
            self.step(7)
        }
    }

    public func resume() { send(8) { $0.append(counted: temporaryMediaPath("video_message_part", "mp4").utf8) } }
    public func stop() { send(10) }
    public func dispose() { send(11) }
    public func stopCapture() { send(12) }

    public func applyTrim(_ range: Range<Double>) -> Signal<Bool, NoError> {
        Signal { subscriber in
            Self.queue.async {
                self.finishTrim(false)
                self.trimmed = { subscriber.putNext($0); subscriber.putCompletion() }
                self.step(9) {
                    $0.append(littleEndian: range.lowerBound.bitPattern)
                    $0.append(littleEndian: range.upperBound.bitPattern)
                    $0.append(counted: temporaryMediaPath("video_message_part", "mp4").utf8)
                }
                if !self.isTrimming { self.finishTrim(false) }
            }
            return ActionDisposable { [weak self] in
                Self.queue.async { if let self, self.isTrimming { self.joining.set(nil) } }
            }
        }
    }

    private func send(_ op: UInt8, _ fill: @escaping (inout [UInt8]) -> Void = { _ in }) { Self.queue.async { self.step(op, fill) } }

    private static func readList<T>(_ reader: inout TelegramRustReader, _ item: (inout TelegramRustReader) -> T?) -> [T]? {
        guard let count = reader.count() else { return nil }
        var out: [T] = []
        out.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let value = item(&reader) else { return nil }
            out.append(value)
        }
        return out
    }

    private static func readTake(_ reader: inout TelegramRustReader) -> VideoTake? {
        reader.string().flatMap { path in reader.f64().map { (path, $0) } }
    }

    private static func strings(_ machine: UInt64, _ op: UInt8) -> [String] {
        guard let bytes = telegram_video_message(machine, [op], 1).bytes else { return [] }
        var reader = TelegramRustReader(bytes)
        return readList(&reader) { $0.string() } ?? []
    }

    private func readyTakes() -> [VideoTake] {
        guard let bytes = telegram_video_message(machine, [16], 1).bytes else { return [] }
        var reader = TelegramRustReader(bytes)
        return Self.readList(&reader, Self.readTake) ?? []
    }

    private func receive(_ event: PlatformVideoMessageEvent) {
        switch event {
        case .ready: step(2)
        case .prepared: step(3)
        case let .ended(seconds): step(5) { $0.append(littleEndian: seconds.bitPattern) }
        case let .failed(reason): step(reason == .deviceRemoved ? 12 : 13, failure: reason)
        case let .thumbnail(image):
            thumbnail = image.cgImage
            if let thumbnail { statePromise.set(.madeThumbnail(thumbnail)) }
        case let .level(level, seconds):
            liveUploading?.fileDidChangedSize(false)
            let segment = seconds.isFinite ? seconds : 0
            powerAndDuration.set(.single((level, completed + segment)))
            step(4) { $0.append(littleEndian: segment.bitPattern) }
        }
    }

    private func finishTrim(_ applied: Bool) {
        let reply = trimmed
        trimmed = nil
        reply?(applied)
    }

    private func step(_ op: UInt8, failure: PlatformCameraFailure = .unavailable, _ fill: (inout [UInt8]) -> Void = { _ in }) {
        var input = [op]
        fill(&input)
        guard let bytes = telegram_video_message(machine, input, input.count).bytes else { return }
        var reader = TelegramRustReader(bytes)
        guard let phase = reader.u8(), let flags = reader.u8(), let completed = reader.f64(), let hasResult = reader.u8() else { return }
        let result = hasResult == 1 ? Self.readTake(&reader) : nil
        guard let count = reader.count() else { return }
        (self.phase, self.flags, self.completed, self.result) = (phase, flags, completed, result)
        for _ in 0 ..< count {
            switch reader.u8() {
            case 0: if let capture { capture.start() } else { step(13) }
            case 1: capture?.stop()
            case 2: if let path = reader.string() { capture?.begin(path) }
            case 3: capture?.end()
            case 4:
                guard let id = reader.word(Int64.self), let paths = Self.readList(&reader, { $0.string() }), let hasRange = reader.u8() else { break }
                let range = hasRange == 1 ? reader.f64().flatMap { low in reader.f64().map { low ..< $0 } } : nil
                guard let path = reader.string() else { break }
                if taken != nil { continue }
                joining.set((joinedVideo(paths, range: range, to: path) |> deliverOn(Self.queue)).start(next: { [weak self] take in
                    self?.step(6) {
                        $0.append(littleEndian: id)
                        $0.append(take == nil ? 0 : 1)
                        if let take {
                            $0.append(counted: take.path.utf8)
                            $0.append(littleEndian: take.seconds.bitPattern)
                        }
                    }
                    if range != nil { self?.finishTrim(take != nil) }
                }))
            case 5:
                joining.set(nil)
                finishTrim(false)
            case 6: if let target = reader.u8() { publish(target, failure) }
            case 7:
                guard let hasSeconds = reader.u8() else { break }
                let seconds = hasSeconds == 1 ? reader.f64() : nil
                guard let sent = reader.u8() else { break }
                notStored(seconds, sent != 0)
            case 8: if let paths = Self.readList(&reader, { $0.string() }) { paths.forEach(removeFile(at:)) }
            default: break
            }
        }
        if !isOriginalTake { liveUploading = nil }
        guard !isEnding, let taken else { return }
        self.taken = nil
        taken(readyTakes())
        guard self.phase != 6 else { return }
        step(11)
        Self.strings(machine, 14).forEach(removeFile(at:))
    }

    private func publish(_ phase: UInt8, _ failure: PlatformCameraFailure) {
        switch phase {
        case 0, 3: break
        case 1: statePromise.set(.startingRecording)
        case 2: statePromise.set(.recording)
        case 4:
            guard let take = result else { return }
            powerAndDuration.set(.single((0, take.seconds)))
            statePromise.set(.paused(info: ChatRecordingPreviewData(path: take.path, duration: take.seconds, waveform: nil, thumb: thumbnail)))
        case 5: statePromise.set(.stoppingRecording)
        case 6:
            guard let take = result else { return }
            if isOriginalTake { liveUploading?.fileDidChangedSize(true) }
            statePromise.set(.finishRecording(path: take.path, duration: Int(take.seconds.rounded(.up)), id: isOriginalTake ? liveUploading?.id : nil, thumb: thumbnail))
        case 7: statePromise.set(.stopped(thumb: thumbnail))
        case 8: statePromise.set(.failed(failure))
        default: break
        }
        if phase == 4 || phase == 6 || phase == 7 { restored?(); restored = nil }
    }
}
