public struct LottieFrameBatch: Equatable {
    package let frame: Int32
    package let count: Int32
    package let step: Int32
    package let width: Int32
    package let height: Int32
    package let bytesPerRow: Int32

    package var frameByteCount: Int { LottieRenderLimits.byteCount(height: height, bytesPerRow: bytesPerRow) }
    public var byteCount: Int { frameByteCount * Int(count) }
    package var lastFrame: Int32 { frame + (count - 1) * step }

    public init?(frame: Int32, count: Int32, step: Int32, width: Int32, height: Int32, bytesPerRow: Int32) {
        typealias Limits = LottieRenderLimits
        guard (0 ... Limits.maximumFrameIndex).contains(frame),
              (1 ... Limits.maximumBatchStep).contains(step),
              Limits.isValidFrame(width: width, height: height, bytesPerRow: bytesPerRow),
              count > 0, Int(count) <= Limits.batchCapacity(frameBytes: Limits.byteCount(height: height, bytesPerRow: bytesPerRow)),
              (count - 1) * step <= Limits.maximumFrameIndex - frame else { return nil }
        self.frame = frame
        self.count = count
        self.step = step
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
    }

    package func fits(start: Int32, end: Int32) -> Bool {
        start >= 0 && frame >= start && end <= LottieRenderLimits.maximumFrameIndex && lastFrame <= end
    }

    package func offset(of index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Int? {
        guard self.width == width, self.height == height, self.bytesPerRow == bytesPerRow, (frame ... lastFrame).contains(index),
              (index - frame) % step == 0 else { return nil }
        return Int((index - frame) / step) * frameByteCount
    }

    public func render(start: Int32, end: Int32, draw: (Int32, Int) -> Bool) -> Bool {
        fits(start: start, end: end) && (0 ..< count).allSatisfy { draw(frame + $0 * step, Int($0) * frameByteCount) }
    }
}
