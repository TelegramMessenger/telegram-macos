import Foundation
import ImageDecodeXPC
import PlatformServices

final class IsolatedGifFrameSource {
    let frameCount: Int
    let size: CGSize
    private let data: Data
    private var client: ImageDecodeClient?
    private var payloadKey: UInt64?
    private let maximumSide: Int
    private let isCancelled: () -> Bool
    private(set) var decodedFrameCount = 0

    init?(_ data: Data, client: ImageDecodeClient, isCancelled: @escaping () -> Bool = { false }) {
        guard !Thread.isMainThread, !isCancelled(), !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes else { return nil }
        let client = client.uncached()
        var options = ImageDecodeOptions(thumbnail: false, transform: false, probeOnly: true)
        options.gifSession = true
        var payloadKey: UInt64?
        guard let metadata = client.decodeSynchronouslyWithStatus(data, options: options, payloadKey: &payloadKey, isCancelled: isCancelled).result,
              !isCancelled(), metadata.typeIdentifier == "com.compuserve.gif",
              (1 ... ImageDecodeLimits.maximumFrames).contains(metadata.frameCount),
              let width = Int(exactly: metadata.originalSize.width), let height = Int(exactly: metadata.originalSize.height),
              ImageDecodeLimits.validOutput(width: width, height: height) else { return nil }
        self.frameCount = metadata.frameCount
        self.size = metadata.originalSize
        self.maximumSide = max(width, height)
        self.data = data
        self.client = client
        self.payloadKey = payloadKey
        self.isCancelled = isCancelled
    }

    func close() { client = nil }

    func frame(at index: Int) -> PlatformMovieFrame? {
        var options = ImageDecodeOptions(maxPixelSize: maximumSide, frameIndex: index, thumbnail: false, transform: false)
        options.gifSession = true
        guard !Thread.isMainThread, !isCancelled(), index == decodedFrameCount, index < frameCount, let client = client,
              let result = client.decodeSynchronouslyWithStatus(data, options: options, payloadKey: &payloadKey, isCancelled: isCancelled).result,
              !isCancelled(), result.typeIdentifier == "com.compuserve.gif", result.frameCount == frameCount,
              let image = result.image, image.width == Int(size.width), image.height == Int(size.height),
              let duration = result.gifFrameDuration, let picture = Platform.current.image(image) else { return nil }
        decodedFrameCount += 1
        return PlatformMovieFrame(image: picture, seconds: duration)
    }
}

public enum IsolatedGifConverter {
    public static func convert(_ data: Data, exportPath: String, client: ImageDecodeClient = .shared, progress: ((Double) -> Void)? = nil, completion: @escaping (String) -> Void, failure: @escaping () -> Void, isCancelled: @escaping () -> Bool) {
        guard !isCancelled() else { return }
        guard let source = IsolatedGifFrameSource(data, client: client, isCancelled: isCancelled) else {
            if !isCancelled() { failure() }
            return
        }
        defer { source.close() }
        let result = Platform.current.mediaEditing?.writeMovie(frames: source.frameCount, size: source.size, to: URL(fileURLWithPath: exportPath), isCancelled: isCancelled) { index in
            let frame = source.frame(at: index)
            if frame != nil { progress?(Double(source.decodedFrameCount) / Double(source.frameCount)) }
            return frame
        }
        switch result {
        case .finished: completion(exportPath)
        case .cancelled: break
        case .failed, nil: failure()
        }
    }
}
