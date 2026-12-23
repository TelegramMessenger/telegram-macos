import Foundation
import CoreMedia
import LottieFrameStorage
import MediaDecodeXPC
import TelegramMediaPlayer
import ColorPalette

extension WebmExportReader {
    init(path: String, layout: WebmFrameLayout, unpremultiply: Bool, reusePixelBuffers: Bool) {
        let decoder = SoftwareVideoSource(path: path, hintVP9: true, unpremultiplyAlpha: unpremultiply, reusePixelBuffers: reusePixelBuffers)
        self.init(layout: layout, fps: decoder.getFramerate(), read: { decoder.readFrame(maxPts: nil).0 }) { frame, width, height, stride in
            guard let buffer = CMSampleBufferGetImageBuffer(frame.sampleBuffer) else { return nil }
            return MediaDecodePixels.webm(buffer, width: width, height: height, bytesPerRow: stride, unpremultiply: unpremultiply, softwareVP9: true)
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
    private let buffer: MediaDecodePrefetch<MediaDecodeVideoFrame, CMTime>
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
            stream.seek(to: time) { accepted in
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
        let queue = DispatchQueue.global(qos: .userInitiated)
        queue.async {
            guard !isCancelled(), let input = IsolatedMediaFileInput(path: path) else { completion(nil); return }
            let deadline = DispatchTime.now() + 10
            var busy = MediaDecodeBackoff(initial: 0.01, maximum: 0.2)
            func attempt() {
                guard !isCancelled() else { completion(nil); return }
                openIsolatedMedia(input: input, audio: false, hardware: hardware, prefetchVideo: false) { result in
                    if case .failure(.busy) = result, !isCancelled(), DispatchTime.now() < deadline {
                        queue.asyncAfter(deadline: .now() + busy.next()) { attempt() }
                        return
                    }
                    guard case let .success(stream) = result else { completion(nil); return }
                    guard !isCancelled() else { stream.close(); completion(nil); return }
                    stream.read { result in
                        guard !isCancelled(), case let .success(.video(first)) = result else { stream.close(); completion(nil); return }
                        completion(IsolatedVideoSource(stream: stream, first: first, capacity: capacity))
                    }
                }
            }
            attempt()
        }
    }

    public func takeFrame(loop: Bool = true) -> MediaDecodePrefetched<MediaDecodeVideoFrame> {
        let value = buffer.take()
        if loop, case .end = value { buffer.seek(to: .zero) }
        return value
    }

    public func seek(to time: CMTime) {
        buffer.seek(to: time)
    }

    public func readFrame(maxPts: CMTime?) -> (MediaTrackFrame?, CGFloat, CGFloat, Bool, Bool) {
        switch takeFrame() {
        case let .value(frame):
            let offset = maxPts.flatMap { CMTimeCompare(frame.pts, $0) < 0 ? $0 : nil } ?? .zero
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
    public let endSeconds: Double

    public init(_ trackFrame: MediaTrackFrame) {
        self.trackFrame = trackFrame
        self.endSeconds = trackFrame.position.seconds + trackFrame.duration.seconds
    }

    public func isEarlier(than other: IsolatedVideoFrame) -> Bool {
        CMTimeCompare(trackFrame.position, other.trackFrame.position) < 0
    }
}

public struct IsolatedVideoLoopState {
    fileprivate var minPts: CMTime?
    fileprivate var maxPts: CMTime?

    public init() {}


    public mutating func reset() {
        minPts = nil
        maxPts = nil
    }

    public mutating func record(_ frame: IsolatedVideoFrame) {
        if minPts == nil || CMTimeCompare(minPts!, frame.trackFrame.position) < 0 {
            let step = CMTimeAdd(frame.trackFrame.position, frame.trackFrame.duration)
            minPts = CMTimeAdd(step, frame.trackFrame.duration)
        }
    }

    public mutating func advanceLoop() {
        maxPts = minPts
        minPts = nil
    }
}

public func isolatedMediaTrackFrame(_ frame: MediaDecodeVideoFrame, offset: CMTime = .zero, filterFrames: ContentFilterVideoFrames?) -> MediaTrackFrame? {
    let imageBuffer = filterFrames?.filtered(frame.pixelBuffer, filter: ContentFilter.current) ?? frame.pixelBuffer
    var format: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: imageBuffer, formatDescriptionOut: &format) == noErr, let format else { return nil }
    var timing = CMSampleTimingInfo(duration: frame.duration, presentationTimeStamp: CMTimeAdd(frame.pts, offset), decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: imageBuffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return nil }
    return MediaTrackFrame(type: .video, sampleBuffer: sample, resetDecoder: false, decoded: true)
}
