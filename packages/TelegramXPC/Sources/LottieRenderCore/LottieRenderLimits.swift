import Foundation

public enum LottieRenderLimits {
    public static let maximumKeyPathLength = 1024
    package static let maximumOptionsSize = 1024
    public static let maximumJSONSize = 32 * 1024 * 1024
    package static let maximumInstances = 16384
    package static let maximumColors = 256
    public static let maximumSide: Int32 = 16384
    public static let maximumFrameBytes = 256 * 1024 * 1024
    public static let maximumBatchFrames: Int32 = 4
    public static let maximumBatchStep: Int32 = 2
    public static let batchByteBudget = 1024 * 1024
    public static let maximumRowBytes = Int(maximumSide) * 4 + 4096
    package static let maximumSurfaceBytes = maximumFrameBytes + maximumRowBytes * 2
    public static let maximumFrameIndex: Int32 = 100_000
    public static let frameRates: ClosedRange<Int32> = 1 ... 240
    public static let renderWatchdog: TimeInterval = 8.0
    public static let slowFrame: TimeInterval = 0.5

    public static func isValidFrame(width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        guard width > 0, height > 0, width <= maximumSide, height <= maximumSide else {
            return false
        }
        guard bytesPerRow >= width * 4, Int(bytesPerRow) <= maximumRowBytes, bytesPerRow % 4 == 0 else {
            return false
        }
        return byteCount(height: height, bytesPerRow: bytesPerRow) <= maximumFrameBytes
    }

    public static func isValidTiming(start: Int32, end: Int32, fps: Int32) -> Bool {
        return start >= 0 && start <= end && end <= maximumFrameIndex && frameRates.contains(fps)
    }

    public static func byteCount(height: Int32, bytesPerRow: Int32) -> Int {
        return Int(height) * Int(bytesPerRow)
    }

    public static func batchCapacity(frameBytes: Int) -> Int {
        guard frameBytes > 0, frameBytes <= maximumFrameBytes else { return 0 }
        return min(Int(maximumBatchFrames), max(1, batchByteBudget / frameBytes))
    }
}
