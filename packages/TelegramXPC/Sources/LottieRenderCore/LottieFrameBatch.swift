public struct LottieFrameBatch {
    private let frame: Int32
    private let count: Int32
    private let step: Int32
    private let frameBytes: Int

    public var byteCount: Int { frameBytes * Int(count) }
    package var frameCount: Int { Int(count) }
    package var frameByteCount: Int { frameBytes }

    public init?(frame: Int32, count: Int32, step: Int32, width: Int32, height: Int32, bytesPerRow: Int32) {
        typealias Limits = LottieRenderLimits
        guard (0 ... Limits.maximumFrameIndex).contains(frame),
              (1 ... Limits.maximumBatchStep).contains(step),
              Limits.isValidFrame(width: width, height: height, bytesPerRow: bytesPerRow) else { return nil }
        let bytes = Limits.byteCount(height: height, bytesPerRow: bytesPerRow)
        guard count > 0, Int(count) <= Limits.batchCapacity(frameBytes: bytes),
              (count - 1) * step <= Limits.maximumFrameIndex - frame else { return nil }
        self.frame = frame
        self.count = count
        self.step = step
        self.frameBytes = bytes
    }

    package func fits(start: Int32, end: Int32) -> Bool {
        start >= 0 && frame >= start && end <= LottieRenderLimits.maximumFrameIndex && frame + (count - 1) * step <= end
    }

    public func render(start: Int32, end: Int32, draw: (Int32, Int) -> Bool) -> Int32 {
        guard fits(start: start, end: end) else { return 0 }
        for index in 0 ..< count {
            guard draw(frame + index * step, Int(index) * frameBytes) else { return 0 }
        }
        return count
    }
}
