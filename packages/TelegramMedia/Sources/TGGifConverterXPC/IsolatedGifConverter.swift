import Foundation
import CoreGraphics
import ImageIO
import ImageDecodeXPC
import TGGifConverter

final class IsolatedGifFrameSource {
    let frameCount: Int
    let size: CGSize
    private let data: Data
    private var client: ImageDecodeClient?
    private let maximumSide: Int
    private let isCancelled: () -> Bool
    private(set) var decodedFrameCount = 0

    init?(_ data: Data, client: ImageDecodeClient, isCancelled: @escaping () -> Bool = { false }) {
        guard !Thread.isMainThread, !isCancelled(), !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes else { return nil }
        let client = client.uncached()
        var options = ImageDecodeOptions(thumbnail: false, transform: false, probeOnly: true)
        options.gifSession = true
        guard let metadata = client.decodeSynchronously(data, options: options, isCancelled: isCancelled),
              !isCancelled(), metadata.typeIdentifier == "com.compuserve.gif",
              (1 ... ImageDecodeLimits.maximumFrames).contains(metadata.frameCount),
              let width = Int(exactly: metadata.originalSize.width), let height = Int(exactly: metadata.originalSize.height),
              ImageDecodeLimits.validOutput(width: width, height: height) else { return nil }
        self.frameCount = metadata.frameCount
        self.size = metadata.originalSize
        self.maximumSide = max(width, height)
        self.data = data
        self.client = client
        self.isCancelled = isCancelled
    }

    func close() { client = nil }

    func frame(at index: Int) -> TGGifConverterFrame? {
        var options = ImageDecodeOptions(maxPixelSize: maximumSide, frameIndex: index, thumbnail: false, transform: false)
        options.gifSession = true
        guard !Thread.isMainThread, !isCancelled(), index == decodedFrameCount, index < frameCount, let client = client,
              let result = client.decodeSynchronously(data, options: options, isCancelled: isCancelled),
              !isCancelled(), result.typeIdentifier == "com.compuserve.gif", result.frameCount == frameCount,
              let image = result.image, image.width == Int(size.width), image.height == Int(size.height),
              let properties = result.properties[kCGImagePropertyGIFDictionary as String] as? [String: Any] else { return nil }
        let duration = (properties[kCGImagePropertyGIFUnclampedDelayTime as String] as? NSNumber)?.doubleValue ?? (properties[kCGImagePropertyGIFDelayTime as String] as? NSNumber)?.doubleValue ?? 0.1
        decodedFrameCount += 1
        return TGGifConverterFrame(image: image, duration: duration)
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
        TGGifConverter.convertFrames(count: UInt(source.frameCount), size: source.size, exportPath: exportPath, frameProvider: { index in
            guard !isCancelled() else { return nil }
            let frame = source.frame(at: Int(index))
            if frame != nil { progress?(Double(source.decodedFrameCount) / Double(source.frameCount)) }
            return frame
        }, completionHandler: completion, errorHandler: failure, cancelHandler: isCancelled)
    }
}
