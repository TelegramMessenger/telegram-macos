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

public protocol PlatformVideoFrameWriter: AnyObject {
    func append(_ image: PlatformImage, atFrame index: Int) -> Bool
    func finish(frameCount: Int) -> Bool
    func cancel()
}

public protocol PlatformVideoMedia: AnyObject {
    func sizeAndDuration(path: String) -> (size: CGSize, duration: Double)?
    func previewImage(path: String, pathExtension: String, maximumSize: CGSize, seconds: Double, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformImage?
    func makeFrameReader(path: String, pathExtension: String, targetFps: Int, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader?
    func makeFrameWriter(url: URL, size: CGSize, fps: Int) -> PlatformVideoFrameWriter?
    func image(fromSampleBuffer sampleBuffer: AnyObject) -> PlatformImage?
}

public extension PlatformVideoMedia {
    func previewImage(path: String, pathExtension: String, maximumSize: CGSize, openByteSource: (() -> PlatformVideoByteSource?)? = nil) -> PlatformImage? {
        previewImage(path: path, pathExtension: pathExtension, maximumSize: maximumSize, seconds: 0, openByteSource: openByteSource)
    }

    func makeFrameReader(path: String, pathExtension: String, targetFps: Int) -> PlatformVideoFrameReader? {
        makeFrameReader(path: path, pathExtension: pathExtension, targetFps: targetFps, openByteSource: nil)
    }
}
