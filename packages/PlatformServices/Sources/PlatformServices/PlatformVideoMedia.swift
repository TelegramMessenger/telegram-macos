import Foundation

public struct PlatformVideoByteSource {
    public let size: Int64
    public let read: (Int64, Int) -> Data?

    public init(size: Int64, read: @escaping (Int64, Int) -> Data?) {
        self.size = size
        self.read = read
    }
}

public protocol PlatformVideoFrameReader: AnyObject {
    var frameCount: Int { get }
    func image(at index: Int) -> PlatformImage?
}

public final class SteppedVideoFrameReader: PlatformVideoFrameReader {
    public let frameCount: Int
    private let rate: Double
    private let targetFps: Int
    private let rewind: () -> Bool
    private let next: () -> (() -> PlatformImage?)?
    private var position = -1
    private var current: PlatformImage?

    public init(duration: Double, frameRate: Double, targetFps: Int, rewind: @escaping () -> Bool, next: @escaping () -> (() -> PlatformImage?)?) {
        rate = frameRate > 0 ? (frameRate * 1000).rounded() / 1000 : Double(targetFps)
        frameCount = max(1, Int(min(duration * Double(targetFps), Double(Int32.max))))
        (self.targetFps, self.rewind, self.next) = (targetFps, rewind, next)
    }

    public func image(at index: Int) -> PlatformImage? {
        let target = Int(Double(index) * rate / Double(targetFps))
        if target < position {
            guard rewind() else { return nil }
            position = -1
        }
        var latest: (() -> PlatformImage?)?
        while position < target, let frame = next() {
            (position, latest) = (position + 1, frame)
        }
        if let image = latest?() { current = image }
        return current
    }
}

public protocol PlatformVideoFrameWriter: AnyObject {
    func append(_ image: PlatformImage, atFrame index: Int) -> Bool
    func finish(frameCount: Int) -> Bool
    func cancel()
}

public protocol PlatformVideoMedia: AnyObject {
    func previewImage(path: String, pathExtension: String, maximumSize: CGSize, seconds: Double, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformImage?
    func makeFrameReader(path: String, pathExtension: String, targetFps: Int, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader?
    func makeFrameWriter(url: URL, size: CGSize, fps: Int, bitRate: Int?, keyFrameInterval: Int?) -> PlatformVideoFrameWriter?
    func image(fromSampleBuffer sampleBuffer: AnyObject) -> PlatformImage?
}

public extension PlatformVideoMedia {
    func previewImage(path: String, pathExtension: String, maximumSize: CGSize, openByteSource: (() -> PlatformVideoByteSource?)? = nil) -> PlatformImage? {
        previewImage(path: path, pathExtension: pathExtension, maximumSize: maximumSize, seconds: 0, openByteSource: openByteSource)
    }

    func makeFrameWriter(url: URL, size: CGSize, fps: Int) -> PlatformVideoFrameWriter? {
        makeFrameWriter(url: url, size: size, fps: fps, bitRate: nil, keyFrameInterval: nil)
    }

    func makeFrameReader(path: String, pathExtension: String, targetFps: Int) -> PlatformVideoFrameReader? {
        makeFrameReader(path: path, pathExtension: pathExtension, targetFps: targetFps, openByteSource: nil)
    }
}
