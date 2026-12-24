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

public struct PlatformVideoSource {
    public let url: URL
    public let contentType: String?
    public let openByteSource: (() -> PlatformVideoByteSource?)?

    public init(url: URL, contentType: String? = nil, openByteSource: (() -> PlatformVideoByteSource?)? = nil) {
        (self.url, self.contentType, self.openByteSource) = (url, contentType, openByteSource)
    }
}

public protocol PlatformVideoThumbnails {
    var duration: (value: Int64, timescale: Int32)? { get }
    func thumbnailTime(at seconds: Double) -> (value: Int64, timescale: Int32)?
    func firstFrame(size: CGSize) -> PlatformImage?
    func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping (Int64, Int32, Int64, PlatformImage?) -> Void) -> () -> Void
}

public protocol PlatformVideoMedia: AnyObject {
    func thumbnails(of source: PlatformVideoSource) -> PlatformVideoThumbnails
    func thumbnails(ofAsset nativeAsset: AnyObject, composition: AnyObject) -> PlatformVideoThumbnails?
    func previewImage(path: String, pathExtension: String, maximumSize: CGSize, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformImage?
    func makeFrameReader(path: String, pathExtension: String, targetFps: Int, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader?
    func makeFrameWriter(url: URL, size: CGSize, fps: Int) -> PlatformVideoFrameWriter?
    func image(fromSampleBuffer sampleBuffer: AnyObject) -> PlatformImage?
}

public extension PlatformVideoMedia {
    func previewImage(path: String, pathExtension: String, maximumSize: CGSize) -> PlatformImage? {
        previewImage(path: path, pathExtension: pathExtension, maximumSize: maximumSize, openByteSource: nil)
    }

    func makeFrameReader(path: String, pathExtension: String, targetFps: Int) -> PlatformVideoFrameReader? {
        makeFrameReader(path: path, pathExtension: pathExtension, targetFps: targetFps, openByteSource: nil)
    }
}
