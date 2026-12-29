import ContentDigest
import Foundation
import ImageDecodeXPC
import LottieRenderCore
import MediaDecodeXPC
import PlatformServices

final class IsolatedMediaDataInput: MediaDecodeInputSource {
    private static let maximumRead = 512 * 1024
    private let data: Data
    let size: Int64
    let identity: String

    init?(data: Data) {
        guard !data.isEmpty else { return nil }
        (self.data, self.size, self.identity) = (data, Int64(data.count), "content:" + SHA256Digest.hexadecimal(SHA256Digest.hash(data)))
    }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        guard offset >= 0, offset <= size, count > 0, count <= Self.maximumRead else { return reply(nil) }
        let start = Int(offset), length = min(Int(count), data.count - start)
        reply(length == 0 ? Data() : data.subdata(in: start ..< start + length))
    }
}

func openIsolatedVideo(data: Data, path: String?, cancellation: MediaDecodeOpenCancellation,
                               isCancelled: @escaping () -> Bool, completion: @escaping (IsolatedVideoSource?) -> Void) {
    if let path, !path.isEmpty {
        IsolatedVideoSource.open(path: path, cancellation: cancellation, isCancelled: isCancelled, completion: completion)
    } else {
        IsolatedVideoSource.open(data: data, cancellation: cancellation, isCancelled: isCancelled, completion: completion)
    }
}

final class IsolatedMediaFrameBackend: FrameSourceMediaBackend {
    private let stillQueue = OperationQueue()

    init() {
        stillQueue.qualityOfService = .userInitiated
        stillQueue.maxConcurrentOperationCount = ImageDecodeLimits.workerCount
    }

    func open(kind: FrameSourceKind, data: Data, path: String?,
              completion: @escaping (Result<FrameSourceMediaSession, FrameSourceBackendError>) -> Void) -> (() -> Void)? {
        let cancellation = MediaDecodeOpenCancellation()
        if kind == .stillImage, !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes {
            let pending = IsolatedMediaCallback()
            pending.set {
                let result = Self.decodeStill(data, isCancelled: { cancellation.isCancelled })
                if !cancellation.isCancelled { completion(result) }
            }
            stillQueue.addOperation { pending.notify() }
            return {
                cancellation.cancel()
                pending.set(nil)
            }
        }
        guard kind == .videoWebm else {
            completion(.failure(FrameSourceBackendError(.invalidRequest, retryable: false)))
            return nil
        }
        openIsolatedVideo(data: data, path: path, cancellation: cancellation, isCancelled: { cancellation.isCancelled }) { source in
            guard !cancellation.isCancelled else { return }
            guard let source else { return completion(.failure(FrameSourceBackendError(.loadFailed, retryable: false))) }
            let width = Int32(source.info.width), height = Int32(source.info.height), rate = Int32(max(1, min(60, source.framerate > 0 ? source.framerate : 30)))
            guard width > 0, height > 0 else { return completion(.failure(FrameSourceBackendError(.invalidReply, retryable: false))) }
            let estimated: Int? = (source.info.durationValue > 0 && source.info.durationTimescale > 0)
                ? { let c = Int((Double(source.info.durationValue) / Double(source.info.durationTimescale) * Double(rate)).rounded())
                    return c > 0 ? min(c, 100_000) : nil }() : nil
            completion(.success(IsolatedWebmFrameSession(source: source, info: FrameSourceInfo(width: width, height: height, frames: estimated, rate: rate, tintable: false), data: data, path: path)))
        }
        return { cancellation.cancel() }
    }

    private static func decodeStill(_ data: Data, isCancelled: @escaping () -> Bool) -> Result<FrameSourceMediaSession, FrameSourceBackendError> {
        let webP = data.count >= 12 && data.starts(with: "RIFF".utf8) && data.dropFirst(8).starts(with: "WEBP".utf8)
        var options = ImageDecodeOptions(thumbnail: webP, transform: webP, format: webP ? .webP : .automatic)
        options.webPSession = webP
        let client = webP ? ImageDecodeClient.shared.uncached() : ImageDecodeClient.shared
        switch client.decodeSynchronouslyWithStatus(data, options: options, isCancelled: isCancelled, timeout: webP ? 2 : nil, retryWhenBusy: !webP) {
        case let .success(result):
            guard let raster = result.raster, raster.width > 0, raster.height > 0 else {
                return .failure(FrameSourceBackendError(.invalidReply, retryable: false))
            }
            let info = FrameSourceInfo(width: Int32(raster.width), height: Int32(raster.height), frames: 1, rate: 1, tintable: false)
            return .success(RemoteStillFrameSession(raster: raster, info: info))
        case .terminalFailure: return .failure(FrameSourceBackendError(.loadFailed, retryable: false))
        case .busy, .unavailable: return .failure(FrameSourceBackendError(.helperLost, retryable: true))
        }
    }

    static func rgbaToBgra(_ rgba: Data, width: Int, height: Int, bytesPerRow: Int) -> Data? {
        let srcRow = width.multipliedReportingOverflow(by: 4)
        guard width > 0, height > 0, !srcRow.overflow, bytesPerRow >= srcRow.partialValue, bytesPerRow % 4 == 0 else { return nil }
        let srcTotal = srcRow.partialValue.multipliedReportingOverflow(by: height), dstTotal = bytesPerRow.multipliedReportingOverflow(by: height)
        guard !srcTotal.overflow, !dstTotal.overflow, rgba.count == srcTotal.partialValue else { return nil }
        let source = [UInt8](rgba)
        var out = [UInt8](repeating: 0, count: dstTotal.partialValue)
        for y in 0 ..< height {
            let sBase = y * srcRow.partialValue, dBase = y * bytesPerRow
            for x in stride(from: 0, to: srcRow.partialValue, by: 4) {
                (out[dBase + x], out[dBase + x + 1], out[dBase + x + 2], out[dBase + x + 3]) = (source[sBase + x + 2], source[sBase + x + 1], source[sBase + x], source[sBase + x + 3])
            }
        }
        return Data(out)
    }
}

protocol WebmFrameProducer: AnyObject {
    func takeFrame(loop: Bool) -> MediaDecodePrefetched<MediaDecodeVideoFrame>
    func setOnAvailable(_ callback: (() -> Void)?)
    func seek(toTimestamp time: MediaDecodeTimestamp?)
}

extension IsolatedVideoSource: WebmFrameProducer {}

final class IsolatedWebmFrameSession: FrameSourceMediaSession {
    let info: FrameSourceInfo
    private let queue = DispatchQueue(label: "org.telegram.FrameSource.webm", qos: .userInitiated), lock = NSLock()
    private let data: Data, path: String?
    private var source: WebmFrameProducer?, cursor = 0, knownFrames: Int?

    init(source: WebmFrameProducer, info: FrameSourceInfo, data: Data, path: String?) {
        (self.source, self.info, self.data, self.path) = (source, info, data, path)
    }

    func close() {
        let existing = lock.withLock { () -> WebmFrameProducer? in
            defer { source = nil }
            return source
        }
        existing?.setOnAvailable(nil)
    }

    func render(first: Int, count: Int, step: Int, width: Int32, height: Int32, bytesPerRow: Int32,
                completion: @escaping (Result<FrameSourceMediaBatch, FrameSourceBackendError>) -> Void) -> (() -> Void)? {
        let cancellation = MediaDecodeRequest()
        let isCancelled = { cancellation.isCancelled || self.lock.withLock { self.source == nil } }
        queue.async {
            self.decodeBatch(first: first, count: count, step: step, width: Int(width), height: Int(height),
                             bytesPerRow: Int(bytesPerRow), isCancelled: isCancelled, completion: completion)
        }
        return { cancellation.cancel() }
    }

    private func decodeBatch(first: Int, count: Int, step: Int, width: Int, height: Int, bytesPerRow: Int,
                             isCancelled: @escaping () -> Bool,
                             completion: @escaping (Result<FrameSourceMediaBatch, FrameSourceBackendError>) -> Void) {
        guard count > 0, step > 0, width > 0, height > 0, bytesPerRow >= width * 4 else {
            return completion(.failure(FrameSourceBackendError(.invalidRequest, retryable: false)))
        }
        var activeSource = lock.withLock { source }
        guard activeSource != nil, !isCancelled() else { return completion(.failure(FrameSourceBackendError(.helperLost, retryable: true))) }
        if let knownFrames, first >= knownFrames {
            return completion(.failure(FrameSourceBackendError(.invalidRequest, retryable: false)))
        }
        var didSeek = false, reopened = false
        func rewindSource(forceReopen: Bool) -> WebmFrameProducer? {
            if !forceReopen, !didSeek, !reopened, let current = activeSource {
                didSeek = true
                current.seek(toTimestamp: MediaDecodeTimestamp.zero)
                cursor = 0
                return current
            }
            guard !reopened else { return nil }
            reopened = true
            guard let replacement = IsolatedVideoSource.openAndWait(data: data, path: path, timeout: 5, isCancelled: isCancelled) else { return nil }
            guard lock.withLock({ guard source != nil else { return false }
                source = replacement
                return true }) else { return nil }
            (activeSource, cursor) = (replacement, 0)
            return replacement
        }
        if first < cursor, rewindSource(forceReopen: false) == nil {
            return completion(.failure(FrameSourceBackendError(.helperLost, retryable: true)))
        }
        let frameByteCount = height * bytesPerRow
        var output = Data(capacity: frameByteCount * count), collected = 0, nextWanted = first, eofReached = false
        func takeNextBlocking() -> MediaDecodePrefetched<MediaDecodeVideoFrame> {
            guard let current = activeSource else { return .failed(.closed) }
            let deadline = DispatchTime.now() + 5.0
            while !isCancelled() {
                let sample = current.takeFrame(loop: false)
                guard case .waiting = sample else { return sample }
                let ready = DispatchSemaphore(value: 0)
                current.setOnAvailable { ready.signal() }
                defer { current.setOnAvailable(nil) }
                let retry = current.takeFrame(loop: false)
                guard case .waiting = retry else { return retry }
                if ready.wait(timeout: min(deadline, .now() + 0.05)) == .timedOut, DispatchTime.now() >= deadline { return .failed(.closed) }
            }
            return .failed(.closed)
        }
        while collected < count && !isCancelled() {
            switch takeNextBlocking() {
            case let .value(frame):
                let index = cursor
                cursor += 1
                if index < nextWanted { continue }
                guard let bgra = frame.pixels.bgra(width: width, height: height, bytesPerRow: bytesPerRow, unpremultiply: false),
                      bgra.count == frameByteCount else {
                    return completion(.failure(FrameSourceBackendError(.invalidReply, retryable: false)))
                }
                output.append(bgra)
                collected += 1
                nextWanted += step
            case .end:
                if cursor > 0 && knownFrames == nil { knownFrames = cursor }
                if collected > 0 {
                    eofReached = true
                    break
                }
                if let knownFrames, first >= knownFrames {
                    return completion(.failure(FrameSourceBackendError(.invalidRequest, retryable: false)))
                }
                return completion(.failure(FrameSourceBackendError(.loadFailed, retryable: false)))
            case .waiting: continue
            case .failed:
                guard !isCancelled() else { return completion(.failure(FrameSourceBackendError(.helperLost, retryable: true))) }
                if collected == 0, rewindSource(forceReopen: true) != nil { continue }
                return completion(.failure(FrameSourceBackendError(.helperLost, retryable: true)))
            }
            if eofReached { break }
        }
        guard !isCancelled() else { return completion(.failure(FrameSourceBackendError(.helperLost, retryable: true))) }
        guard collected > 0 else { return completion(.failure(FrameSourceBackendError(.loadFailed, retryable: false))) }
        let isLast = eofReached || (knownFrames.map { first + (collected - 1) * step + 1 >= $0 } ?? false)
        completion(.success(FrameSourceMediaBatch(rowBytes: bytesPerRow, bytes: output, count: collected, isLast: isLast, discoveredFrames: knownFrames)))
    }
}

private final class RemoteStillFrameSession: FrameSourceMediaSession {
    let info: FrameSourceInfo
    private let lock = NSLock()
    private var raster: PlatformImage?
    init(raster: PlatformImage, info: FrameSourceInfo) { (self.raster, self.info) = (raster, info) }
    func close() { lock.withLock { raster = nil } }

    func render(first: Int, count: Int, step: Int, width: Int32, height: Int32, bytesPerRow: Int32,
                completion: @escaping (Result<FrameSourceMediaBatch, FrameSourceBackendError>) -> Void) -> (() -> Void)? {
        guard let image = lock.withLock({ raster }) else {
            completion(.failure(FrameSourceBackendError(.helperLost, retryable: true)))
            return nil
        }
        let w = Int(width), h = Int(height), row = Int(bytesPerRow)
        guard w > 0, h > 0, row >= w * 4,
              let pixels = image.pixels(width: w, height: h, colorSpace: .sRGB),
              let bgra = IsolatedMediaFrameBackend.rgbaToBgra(pixels.premultipliedRGBA, width: w, height: h, bytesPerRow: row) else {
            completion(.failure(FrameSourceBackendError(.invalidReply, retryable: false)))
            return nil
        }
        completion(.success(FrameSourceMediaBatch(rowBytes: row, bytes: bgra, count: 1, isLast: true, discoveredFrames: nil)))
        return nil
    }
}
