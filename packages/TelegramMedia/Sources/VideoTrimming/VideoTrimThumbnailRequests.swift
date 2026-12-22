import Foundation

struct VideoTrimThumbnailRequests {
    struct Request {
        let size: CGSize
        let count: Int
        fileprivate let pixelSize: CGSize
        fileprivate let generation: Int
    }

    enum Update { case replace, refresh }

    private static let maximumCount = 64
    private var generation = 0
    private var current: Request?
    private var receivedImages = false

    mutating func begin(stripWidth: CGFloat, displaySize: CGSize, pixelSize: (CGSize) -> CGSize) -> Request? {
        guard stripWidth.isFinite, stripWidth > 1, displaySize.width.isFinite, displaySize.height.isFinite, displaySize.width > 0, displaySize.height > 0 else { return nil }
        let aspect = max(0.5, displaySize.width / displaySize.height)
        let width = ceil(max(VideoTrimModel.stripHeight * aspect, stripWidth / CGFloat(Self.maximumCount)))
        guard width.isFinite, let count = Int(exactly: ceil(stripWidth / width)), (1 ... Self.maximumCount).contains(count) else { return nil }
        let size = CGSize(width: width, height: VideoTrimModel.stripHeight)
        let pixels = pixelSize(size)
        guard pixels.width > 0, pixels.height > 0, pixels.width <= 4096, pixels.height <= 4096 else { return nil }
        if let current, current.count == count, current.pixelSize.width == pixels.width, current.pixelSize.height == pixels.height { return nil }
        generation += 1
        let request = Request(size: size, count: count, pixelSize: pixels, generation: generation)
        current = request
        receivedImages = false
        return request
    }

    mutating func update(for request: Request, imageCount: Int) -> Update? {
        guard current?.generation == request.generation, imageCount > 0 else { return nil }
        if receivedImages { return .refresh }
        receivedImages = true
        return .replace
    }

    mutating func cancel() { current = nil }
}
