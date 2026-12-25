import Foundation
import LottieFrameStorage
#if canImport(MacVideoPixels) && !LOOM_PORTABLE
import MacVideoPixels
#endif
import MediaDecodeXPC
import ColorPalette

extension WebmExportReader {
    init(path: String, layout: WebmFrameLayout, unpremultiply: Bool, cachedFps: Int, cacheFinished: Bool) {
        let fallbackFps = cachedFps > 0 ? cachedFps : 30
        guard !cacheFinished else {
            self.init(fps: fallbackFps)
            return
        }
        do { _ = try FileManager.default.attributesOfItem(atPath: path) } catch CocoaError.fileReadNoSuchFile {
            self.init(fps: fallbackFps) { .end }
            return
        } catch {}
        guard let source = IsolatedVideoSource.openAndWait(path: path) else {
            self.init(fps: fallbackFps)
            return
        }
        let fps = source.framerate > 0 ? source.framerate : fallbackFps
        self.init(layout: layout, fps: fps, read: { () -> Read<MediaDecodeVideoFrame> in
            switch source.takeFrame(loop: false) {
            case let .value(frame): return .sample(frame)
            case .waiting: return .waiting
            case .end: return .end
            case .failed: return .failed
            }
        }, onAvailable: { source.setOnAvailable($0) }) { frame, width, height, stride in
            frame.pixels.bgra(width: width, height: height, bytesPerRow: stride, unpremultiply: unpremultiply)
        }
    }
}

private final class IsolatedVideoAvailability {
    private let lock = NSLock()
    private var callback: (() -> Void)?

    func set(_ callback: (() -> Void)?) {
        lock.lock()
        self.callback = callback
        lock.unlock()
    }

    func notify() {
        lock.lock()
        let callback = self.callback
        lock.unlock()
        callback?()
    }
}

public final class IsolatedVideoSource {
    public let filterFrames = ContentFilterVideoFrames()
    public let info: MediaDecodeInfo
    public let framerate: Int
    private let stream: MediaDecodeStream
    private let buffer: MediaDecodePrefetch<MediaDecodeVideoFrame, MediaDecodeTimestamp?>
    private let availability = IsolatedVideoAvailability()

    private init(stream: MediaDecodeStream, first: MediaDecodeVideoFrame, capacity: Int) {
        self.stream = stream
        self.info = stream.info
        self.framerate = Int(stream.info.frameRate)
        let availability = self.availability
        var initial: MediaDecodeVideoFrame? = first
        self.buffer = MediaDecodePrefetch(capacity: capacity, read: { completion in
            if let first = initial {
                initial = nil
                completion(.success(first))
                availability.notify()
            } else {
                stream.read { result in
                    switch result {
                    case let .success(.video(frame)): completion(.success(frame))
                    case .success(nil): completion(.success(nil))
                    case .success(.audio): completion(.failure(.invalidReply))
                    case let .failure(error): completion(.failure(error))
                    }
                    availability.notify()
                }
            }
        }, seek: { time, completion in
            stream.seek(toTimestamp: time) { accepted in
                completion(accepted)
                if !accepted {
                    availability.notify()
                }
            }
        })
        self.buffer.start()
    }

    deinit {
        availability.set(nil)
        buffer.close()
        stream.close()
    }

    public func setOnAvailable(_ callback: (() -> Void)?) {
        availability.set(callback)
    }

    public static func open(path: String, hardware: Bool = false, capacity: Int = 1, isCancelled: @escaping () -> Bool = { false }, completion: @escaping (IsolatedVideoSource?) -> Void) {
        open(path: path, hardware: hardware, capacity: capacity, cancellation: nil, isCancelled: isCancelled, completion: completion)
    }

    public static func openAndWait(path: String) -> IsolatedVideoSource? {
        let cancellation = MediaDecodeOpenCancellation()
        let source: IsolatedVideoSource? = WebmExportReader.open { open(path: path, hardware: false, capacity: 1, cancellation: cancellation, isCancelled: $0, completion: $1) }
        if source == nil { cancellation.cancel() }
        return source
    }

    private static func open(path: String, hardware: Bool, capacity: Int, cancellation: MediaDecodeOpenCancellation?, isCancelled: @escaping () -> Bool, completion: @escaping (IsolatedVideoSource?) -> Void) {
        let queue = DispatchQueue.global(qos: .userInitiated)
        queue.async {
            guard !isCancelled(), let input = IsolatedMediaFileInput(path: path, cancellation: cancellation) else { completion(nil); return }
            func start(_ reply: @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) {
                if let cancellation {
                    MediaDecodeClient.shared.openCancellableLocalInput(input, size: input.size, identity: input.identity, audio: false, hardware: hardware, cancellation: cancellation, completion: reply)
                } else {
                    openIsolatedMedia(input: input, audio: false, hardware: hardware, prefetchVideo: false, completion: reply)
                }
            }
            let deadline = DispatchTime.now() + 10
            var busy = MediaDecodeBackoff(initial: 0.01, maximum: 0.2)
            func attempt() {
                guard !isCancelled() else { completion(nil); return }
                start { result in
                    if case .failure(.busy) = result, !isCancelled(), DispatchTime.now() < deadline {
                        queue.asyncAfter(deadline: .now() + busy.next()) { attempt() }
                        return
                    }
                    guard case let .success(stream) = result else { completion(nil); return }
                    guard !isCancelled() else { stream.close(); completion(nil); return }
                    func readFirst() {
                        stream.read { result in
                            if case .failure(.busy) = result, !isCancelled(), DispatchTime.now() < deadline {
                                queue.asyncAfter(deadline: .now() + busy.next()) { readFirst() }
                                return
                            }
                            guard !isCancelled(), case let .success(.video(first)) = result else { stream.close(); completion(nil); return }
                            completion(IsolatedVideoSource(stream: stream, first: first, capacity: capacity))
                        }
                    }
                    readFirst()
                }
            }
            attempt()
        }
    }

    public func takeFrame(loop: Bool = true) -> MediaDecodePrefetched<MediaDecodeVideoFrame> {
        let value = buffer.take()
        if loop, case .end = value { buffer.seek(to: MediaDecodeTimestamp.zero) }
        return value
    }

    public func seek(toTimestamp time: MediaDecodeTimestamp?) {
        buffer.seek(to: time)
    }

    public func readFrame(maxPts: MediaDecodeTimestamp?) -> (MediaTrackFrame?, CGFloat, CGFloat, Bool, Bool) {
        switch takeFrame() {
        case let .value(frame):
            let offset = maxPts.flatMap { maximum in
                frame.presentationTimestamp.map { $0 < maximum } == true ? maximum : nil
            } ?? .zero
            return (isolatedMediaTrackFrame(frame, offset: offset, filterFrames: filterFrames), CGFloat(info.rotationRadians), CGFloat(info.sampleAspectRatio), false, false)
        case .end:
            return (nil, CGFloat(info.rotationRadians), CGFloat(info.sampleAspectRatio), true, false)
        case .failed:
            return (nil, CGFloat(info.rotationRadians), CGFloat(info.sampleAspectRatio), false, true)
        case .waiting:
            return (nil, CGFloat(info.rotationRadians), CGFloat(info.sampleAspectRatio), false, false)
        }
    }

    public func readLoopFrame(state: IsolatedVideoLoopState) -> (IsolatedVideoFrame?, CGFloat, CGFloat, Bool, Bool) {
        let result = readFrame(maxPts: state.maxPts)
        return (result.0.map(IsolatedVideoFrame.init), result.1, result.2, result.3, result.4)
    }
}

public struct IsolatedVideoFrame {
    public let trackFrame: MediaTrackFrame
    fileprivate let timing: MediaDecodeVideoSampleTiming
    public var endSeconds: Double { timing.endSeconds }

    public init(_ trackFrame: MediaTrackFrame) {
        self.trackFrame = trackFrame
        self.timing = MediaDecodeVideoSampleTiming(trackFrame.sampleBuffer)
    }

    public func isEarlier(than other: IsolatedVideoFrame) -> Bool {
        guard let position = timing.position else { return false }
        return other.timing.position.map { position < $0 } ?? true
    }
}

public struct IsolatedVideoLoopState {
    private var minPts: MediaDecodeTimestamp?
    fileprivate var maxPts: MediaDecodeTimestamp?

    public init() {}

    public mutating func reset() {
        minPts = nil
        maxPts = nil
    }

    public mutating func record(_ frame: IsolatedVideoFrame) {
        guard let position = frame.timing.position, let duration = frame.timing.duration,
              minPts.map({ $0 < position }) ?? true else { return }
        minPts = position.adding(duration)?.adding(duration)
    }

    public mutating func advanceLoop() {
        maxPts = minPts
        minPts = nil
    }
}

public func isolatedMediaTrackFrame(_ frame: MediaDecodeVideoFrame, offset: MediaDecodeTimestamp = .zero, filterFrames: ContentFilterVideoFrames?) -> MediaTrackFrame? {
    guard let source = frame.pixels.native else { return nil }
    let imageBuffer = filterFrames?.filtered(source, filter: ContentFilter.current) ?? source
    return frame.displaySample(pixelBuffer: imageBuffer, offset: offset).map {
        MediaTrackFrame(type: .video, sampleBuffer: $0, resetDecoder: false, decoded: true)
    }
}
