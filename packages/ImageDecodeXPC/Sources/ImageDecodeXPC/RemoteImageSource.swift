import AppKit
import Foundation
import ImageIO
import Darwin

public final class RemoteImageSource {
    private let lock = NSLock()
    private var data: Data
    private var incremental: Bool
    private var generation: UInt64 = 0
    private var metadata: [Int: ImageDecodeResult] = [:]
    private var frameCount: Int?
    private var payloadKey: UInt64?
    private var terminalFailure = false
    private var sourceIdentity: String?
    private let client: ImageDecodeClient

    public var hasTerminalFailure: Bool {
        lock.lock()
        let failed = terminalFailure
        let data = self.data
        let payloadKey = self.payloadKey
        lock.unlock()
        if failed { return true }
        if let payloadKey = payloadKey { return client.isPayloadPoisoned(key: payloadKey) }
        return (data.count <= ImageDecodeLimits.maximumMainThreadLookupBytes || !Thread.isMainThread) && client.isPayloadPoisoned(data)
    }

    init(data: Data, incremental: Bool = false, sourceIdentity: String? = nil, client: ImageDecodeClient = .shared) {
        self.data = data
        self.incremental = incremental
        self.sourceIdentity = incremental ? nil : sourceIdentity
        self.client = client
    }

    fileprivate func update(_ data: Data, complete: Bool) {
        lock.lock()
        if self.data != data { terminalFailure = false }
        self.data = data.count <= ImageDecodeLimits.maximumInputBytes ? data : Data()
        incremental = !complete
        sourceIdentity = nil
        generation &+= 1
        payloadKey = nil
        metadata.removeAll()
        frameCount = nil
        lock.unlock()
    }

    fileprivate func result(index: Int, options: CFDictionary?, thumbnail: Bool, probe: Bool) -> ImageDecodeResult? {
        guard index >= 0, !hasTerminalFailure else { return nil }
        lock.lock()
        if let frameCount = frameCount, index >= frameCount { lock.unlock(); return nil }
        if probe, let cached = metadata[index] {
            lock.unlock()
            return cached
        }
        let data = self.data
        let incremental = self.incremental
        let sourceIdentity = self.sourceIdentity
        let generation = self.generation
        var payloadKey = self.payloadKey
        lock.unlock()
        let dictionary = options as? [String: Any] ?? [:]
        var request = ImageDecodeOptions()
        if let value = dictionary[kCGImageSourceThumbnailMaxPixelSize as String] as? NSNumber {
            guard value.doubleValue.isFinite, value.doubleValue >= 1, value.doubleValue <= Double(ImageDecodeLimits.maximumSide) else { return nil }
            request.maxPixelSize = value.intValue
        }
        request.frameIndex = index
        request.thumbnail = thumbnail
        request.transform = thumbnail && (dictionary[kCGImageSourceCreateThumbnailWithTransform as String] as? NSNumber)?.boolValue == true
        request.incremental = incremental
        request.probeOnly = probe
        request.sourceIdentity = sourceIdentity
        let outcome = client.decodeSynchronouslyWithStatus(data, options: request, payloadKey: &payloadKey)
        lock.lock()
        defer { lock.unlock() }
        guard generation == self.generation else { return nil }
        self.payloadKey = payloadKey
        switch outcome {
        case let .success(result):
            frameCount = result.frameCount
            if probe, metadata.count < 16 { metadata[index] = result }
            return result
        case .terminalFailure:
            terminalFailure = !incremental || payloadKey.map { client.isPayloadPoisoned(key: $0) } == true
            metadata.removeAll()
            return nil
        case .unavailable, .busy:
            return nil
        }
    }
}

public func remoteImageSourceCreateWithData(_ data: CFData, _ options: CFDictionary?, sourceIdentity: String? = nil) -> RemoteImageSource? {
    let data = data as Data
    guard !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes else { return nil }
    return RemoteImageSource(data: data, sourceIdentity: sourceIdentity)
}

public func isolatedImageData(contentsOf url: URL) -> Data? {
    guard url.isFileURL else { return nil }
    let descriptor = url.withUnsafeFileSystemRepresentation { path in
        path.map { Darwin.open($0, O_RDONLY | O_NONBLOCK | O_CLOEXEC) } ?? -1
    }
    guard descriptor >= 0 else { return nil }
    defer { Darwin.close(descriptor) }
    var status = stat()
    guard Darwin.fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
          status.st_size > 0, status.st_size <= ImageDecodeLimits.maximumInputBytes else { return nil }
    var data = Data(count: Int(status.st_size))
    let complete = data.withUnsafeMutableBytes { bytes -> Bool in
        guard let base = bytes.baseAddress else { return false }
        var offset = 0
        while offset < bytes.count {
            let count = Darwin.read(descriptor, base.advanced(by: offset), bytes.count - offset)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            offset += count
        }
        return true
    }
    guard complete else { return nil }
    var extra: UInt8 = 0
    while true {
        let count = Darwin.read(descriptor, &extra, 1)
        if count < 0, errno == EINTR { continue }
        guard count == 0 else { return nil }
        break
    }
    return data
}

public func remoteImageSourceCreateWithURL(_ url: CFURL, _ options: CFDictionary?) -> RemoteImageSource? {
    guard let data = isolatedImageData(contentsOf: url as URL) else { return nil }
    return remoteImageSourceCreateWithData(data as CFData, options)
}

public func remoteImageSourceCreateIncremental(_ options: CFDictionary?) -> RemoteImageSource {
    return RemoteImageSource(data: Data(), incremental: true)
}

public func remoteImageSourceUpdateData(_ source: RemoteImageSource, _ data: CFData, _ complete: Bool) {
    source.update(data as Data, complete: complete)
}

public func remoteImageSourceCreateImageAtIndex(_ source: RemoteImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? {
    return source.result(index: index, options: options, thumbnail: false, probe: false)?.image
}

public func remoteImageSourceCreateThumbnailAtIndex(_ source: RemoteImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? {
    return source.result(index: index, options: options, thumbnail: true, probe: false)?.image
}

public func remoteImageSourceCopyPropertiesAtIndex(_ source: RemoteImageSource, _ index: Int, _ options: CFDictionary?) -> CFDictionary? {
    return source.result(index: index, options: options, thumbnail: false, probe: true)?.properties as CFDictionary?
}

public func remoteImageSourceGetCount(_ source: RemoteImageSource) -> Int {
    return source.result(index: 0, options: nil, thumbnail: false, probe: true)?.frameCount ?? 0
}

public func remoteImageSourceGetType(_ source: RemoteImageSource) -> CFString? {
    return source.result(index: 0, options: nil, thumbnail: false, probe: true)?.typeIdentifier as CFString?
}

public func isolatedCGImage(data: Data, maxPixelSize: Int = 4096, client: ImageDecodeClient = .shared, displayColorSpace: ImageDecodeColorSpace? = nil, preservingSourceColorSpace: Bool = false, preservingSourceBitDepth: Bool = false, sourceIdentity: String? = nil) -> CGImage? {
    var options = ImageDecodeOptions()
    options.sourceIdentity = sourceIdentity
    options.maxPixelSize = maxPixelSize
    options.displayColorSpace = displayColorSpace
    options.preserveSourceColorSpace = preservingSourceColorSpace
    options.preserveSourceBitDepth = preservingSourceColorSpace && preservingSourceBitDepth
    return client.decodeSynchronously(data, options: options)?.image
}

public extension NSImage {
    convenience init?(isolatedData data: Data, displayColorSpace: ImageDecodeColorSpace? = nil, preservingSourceColorSpace: Bool = false, sourceIdentity: String? = nil) {
        guard let image = isolatedCGImage(data: data, displayColorSpace: displayColorSpace, preservingSourceColorSpace: preservingSourceColorSpace, sourceIdentity: sourceIdentity) else { return nil }
        self.init(cgImage: image, size: CGSize(width: image.width, height: image.height))
    }

    convenience init?(isolatedContentsOfFile path: String, displayColorSpace: ImageDecodeColorSpace? = nil, preservingSourceColorSpace: Bool = false) {
        let url = URL(fileURLWithPath: path)
        guard let data = isolatedImageData(contentsOf: url) else { return nil }
        self.init(isolatedData: data, displayColorSpace: displayColorSpace, preservingSourceColorSpace: preservingSourceColorSpace, sourceIdentity: isolatedFileIdentity(url, count: data.count))
    }

    convenience init?(isolatedContentsOf url: URL, displayColorSpace: ImageDecodeColorSpace? = nil, preservingSourceColorSpace: Bool = false) {
        guard let data = isolatedImageData(contentsOf: url) else { return nil }
        self.init(isolatedData: data, displayColorSpace: displayColorSpace, preservingSourceColorSpace: preservingSourceColorSpace, sourceIdentity: isolatedFileIdentity(url, count: data.count))
    }
}

public func isolatedFileIdentity(_ url: URL, count: Int) -> String? {
    guard url.isFileURL else { return nil }
    var info = stat()
    guard stat(url.path, &info) == 0, Int(info.st_size) == count else { return nil }
    return "file:\(url.path):\(info.st_size):\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec):\(info.st_ino)"
}

public struct RemoteWebPImageFrame {
    public let image: NSImage?
    public let duration: TimeInterval
}

public final class RemoteWebPImageDecoder {
    public enum Initialization {
        case ready(RemoteWebPImageDecoder)
        case busy
        case unavailable
        case terminalFailure
    }

    private let data: Data
    private let payloadKey: UInt64
    private let scale: CGFloat
    private let client: ImageDecodeClient
    private let lock = NSLock()
    private var terminalFailure = false
    public var hasTerminalFailure: Bool {
        lock.lock()
        let failed = terminalFailure
        lock.unlock()
        return failed || client.isPayloadPoisoned(key: payloadKey)
    }
    public let frameCount: UInt
    public let width: UInt
    public let height: UInt

    public static func prepare(data: Data, scale: CGFloat, client: ImageDecodeClient = .shared, timeout: TimeInterval = 2, completion: @escaping (Initialization) -> Void) -> ImageDecodeTask {
        guard scale.isFinite, scale > 0 else {
            completion(.terminalFailure)
            return ImageDecodeTask {}
        }
        let client = client.uncached()
        return client.decodeWithStatus(data, options: probeOptions, timeout: timeout) { outcome in
            switch outcome {
            case let .success(result):
                guard result.frameCount > 0 else { completion(.terminalFailure); return }
                completion(.ready(RemoteWebPImageDecoder(data: data, scale: scale, client: client, result: result)))
            case .busy:
                completion(.busy)
            case .unavailable:
                completion(.unavailable)
            case .terminalFailure:
                completion(.terminalFailure)
            }
        }
    }

    private static var probeOptions: ImageDecodeOptions {
        var options = ImageDecodeOptions()
        options.format = .webP
        options.probeOnly = true
        options.webPSession = true
        return options
    }

    public convenience init?(data: Data, scale: CGFloat, client: ImageDecodeClient = .shared, isCancelled: (() -> Bool)? = nil) {
        guard scale.isFinite, scale > 0 else { return nil }
        let client = client.uncached()
        guard let result = client.decodeSynchronouslyWithStatus(data, options: Self.probeOptions, isCancelled: isCancelled, timeout: 2, retryWhenBusy: false).result, result.frameCount > 0 else { return nil }
        self.init(data: data, scale: scale, client: client, result: result)
    }

    private init(data: Data, scale: CGFloat, client: ImageDecodeClient, result: ImageDecodeResult) {
        self.client = client
        self.data = data
        self.payloadKey = ImageDecodeSessionState.key(data)
        self.scale = scale
        self.frameCount = UInt(result.frameCount)
        self.width = UInt(result.originalSize.width)
        self.height = UInt(result.originalSize.height)
    }

    public func frame(at index: UInt, decodeForDisplay: Bool, isCancelled: (() -> Bool)? = nil) -> RemoteWebPImageFrame? {
        guard index < frameCount, !hasTerminalFailure else { return nil }
        var options = ImageDecodeOptions()
        options.format = .webP
        options.frameIndex = Int(index)
        options.webPSession = true
        let outcome = client.decodeSynchronouslyWithStatus(data, options: options, isCancelled: isCancelled, timeout: 2, retryWhenBusy: false)
        if case .terminalFailure = outcome {
            lock.lock()
            terminalFailure = true
            lock.unlock()
        }
        guard let result = outcome.result, let image = result.image else { return nil }
        return RemoteWebPImageFrame(image: NSImage(cgImage: image, size: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)), duration: (result.properties["duration"] as? NSNumber)?.doubleValue ?? 0.1)
    }
}

public func isolatedWebPImage(_ data: Data) -> NSImage? {
    var options = ImageDecodeOptions()
    options.format = .webP
    guard let image = ImageDecodeClient.shared.decodeSynchronously(data, options: options)?.image else { return nil }
    return NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
}

private func imageDecodeColor(_ color: NSColor?) -> [Double]? {
    guard let color = color?.usingColorSpace(.deviceRGB) else { return nil }
    return [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent), Double(color.alphaComponent)]
}

public func isolatedRenderPreparedImage(_ data: Data, _ size: CGSize, _ backgroundColor: NSColor, _ scale: CGFloat) -> NSImage? {
    var options = ImageDecodeOptions()
    options.format = .svgPrepared
    options.size = size
    options.scale = Double(scale)
    options.backgroundRGBA = imageDecodeColor(backgroundColor)
    guard let image = ImageDecodeClient.shared.decodeSynchronously(data, options: options)?.image else { return nil }
    return NSImage(cgImage: image, size: size)
}

public func isolatedDrawSvgImageNano(_ data: Data, _ size: CGSize, _ slots: [[String: Any]]?) -> NSImage? {
    var options = ImageDecodeOptions()
    options.format = .svgNano
    options.size = size
    if let slots = slots {
        guard slots.count <= 16 else { return nil }
        for slot in slots {
            guard let image = slot["image"] as? NSImage, let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let item = ImageDecodeSVGSlot(image: pixels, pattern: (slot["pattern"] as? NSNumber)?.boolValue ?? false) else { return nil }
            options.svgSlots.append(item)
        }
    }
    guard let image = ImageDecodeClient.shared.decodeSynchronously(data, options: options)?.image else { return nil }
    return NSImage(cgImage: image, size: size)
}

public func isolatedSVGSlotsData(_ data: Data, _ size: CGSize) -> [String: Any]? {
    var options = ImageDecodeOptions()
    options.format = .svgSlots
    options.size = size
    options.probeOnly = true
    return ImageDecodeClient.shared.decodeSynchronously(data, options: options)?.properties
}
