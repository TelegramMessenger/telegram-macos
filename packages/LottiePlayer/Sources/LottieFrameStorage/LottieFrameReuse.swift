package enum LottieCachedFrame: Equatable {
    case decoded([UInt8])
    case sameAsPrevious
}

package struct LottieFrameReuse {
    private let enabled: Bool
    private var lastFrame: Int?
    private var lastBytes: [UInt8] = []

    package init(enabled: Bool) {
        self.enabled = enabled
    }

    package mutating func read(frame: Int, previousFrame: Int?, compressed: (bytes: [UInt8], count: Int)?,
                               decode: ([UInt8], Int) -> [UInt8]?) -> LottieCachedFrame? {
        guard let compressed else {
            lastFrame = nil
            return nil
        }
        if let previousFrame, previousFrame == lastFrame, compressed.count == lastBytes.count,
           compressed.bytes.prefix(compressed.count) == lastBytes[...] {
            lastFrame = frame
            return .sameAsPrevious
        }
        guard let pixels = decode(compressed.bytes, compressed.count) else {
            lastFrame = nil
            return nil
        }
        if enabled {
            lastBytes.replaceSubrange(lastBytes.indices, with: compressed.bytes.prefix(compressed.count))
            lastFrame = frame
        }
        return .decoded(pixels)
    }
}
