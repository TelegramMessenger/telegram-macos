import Foundation
import IOSurface

@objc public protocol LottieRenderServiceXPC {
    func ping(reply: @escaping (Bool) -> Void)
    func attachBoard(_ board: IOSurface)
    func open(_ json: Data, options: Data, slot: Int32, reply: @escaping (Int64, Int32, Int32, Int32) -> Void)
    func setColor(_ id: Int64, keyPath: String, red: Double, green: Double, blue: Double)
    func attach(_ id: Int64, surface: IOSurface)
    func render(_ id: Int64, frame: Int32, count: Int32, step: Int32, width: Int32, height: Int32, bytesPerRow: Int32, reply: @escaping (Int32, Double) -> Void)
    func close(_ id: Int64, reply: @escaping () -> Void)
    #if DEBUG
    @objc optional func bootstrapStatus(reply: @escaping (Data) -> Void)
    #endif
}

public enum LottieRenderXPCInterface {
    public static let bundleName = "LottieRenderService.xpc"
    public static let maximumJSONSize = 32 * 1024 * 1024
    public static let maximumSide: Int32 = 16384
    public static let maximumFrameBytes = 256 * 1024 * 1024
    public static let maximumInstancesPerConnection = 4096
    public static let instanceLimitReached: Int64 = -1
    public static let maximumKeyPathLength = 1024
    public static let renderWatchdog: TimeInterval = 8.0
    public static let maximumBatchFrames: Int32 = 4
    public static let maximumBatchStep: Int32 = 2
    public static let batchByteBudget = 1024 * 1024
    public static let maximumRowBytes = Int(maximumSide) * 4 + 4096
    public static let boardSlots = 4096
    public static let boardSlotBusy: UInt32 = 1
    public static let boardSlotIdle: UInt32 = 0
    public static let boardSlotCulprit: UInt32 = 2
    public static let untrackedSlot: Int32 = -1
    public static let maximumFrameIndex: Int32 = 100_000
    public static let frameRates: ClosedRange<Int32> = 1 ... 240

    public static func service() -> NSXPCInterface {
        return NSXPCInterface(with: LottieRenderServiceXPC.self)
    }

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

    public static var maximumSurfaceBytes: Int {
        return max(maximumFrameBytes, batchByteBudget * Int(maximumBatchFrames)) + maximumRowBytes * 2
    }

    public static var boardBytes: Int {
        return boardSlots * MemoryLayout<UInt32>.size
    }

    static func boardIndex(_ slot: Int32, board: IOSurface) -> Int? {
        guard slot >= 0, Int(slot) < min(boardSlots, board.allocationSize / MemoryLayout<UInt32>.size) else {
            return nil
        }
        return Int(slot)
    }

    public static func readBoard(_ board: IOSurface, slot: Int32) -> UInt32 {
        guard let index = boardIndex(slot, board: board) else {
            return boardSlotIdle
        }
        board.lock(options: .readOnly, seed: nil)
        let value = board.baseAddress.load(fromByteOffset: index * MemoryLayout<UInt32>.size, as: UInt32.self)
        board.unlock(options: .readOnly, seed: nil)
        return value
    }

    public static func boardSlotAddress(_ board: IOSurface, slot: Int32) -> UnsafeMutablePointer<UInt32>? {
        guard let index = boardIndex(slot, board: board) else {
            return nil
        }
        return board.baseAddress.assumingMemoryBound(to: UInt32.self).advanced(by: index)
    }

    public static func writeBoard(_ board: IOSurface, slot: Int32, value: UInt32) {
        guard let index = boardIndex(slot, board: board) else {
            return
        }
        board.lock(options: [], seed: nil)
        board.baseAddress.storeBytes(of: value, toByteOffset: index * MemoryLayout<UInt32>.size, as: UInt32.self)
        board.unlock(options: [], seed: nil)
    }

    public static func makeSurface(byteCount: Int, rowBytes: Int) -> IOSurface? {
        let aligned = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, max(16, rowBytes))
        let rows = max(1, (byteCount + aligned - 1) / aligned)
        guard let surface = IOSurface(properties: [
            .width: aligned / 4,
            .height: rows,
            .bytesPerElement: 4,
            .bytesPerRow: aligned,
            .pixelFormat: 0x42475241
        ]), surface.allocationSize >= byteCount else {
            return nil
        }
        return surface
    }
}

public struct LottieRenderOptions: Codable, Hashable {
    public var fitzModifier: Int32?
    public var color: [Double]?
    public var maximumOutputSize: Int

    public init(fitzModifier: Int32? = nil, color: [Double]? = nil, maximumOutputSize: Int = 8 * 1024 * 1024) {
        self.fitzModifier = fitzModifier
        self.color = color
        self.maximumOutputSize = maximumOutputSize
    }

    public var isValid: Bool {
        if let fitzModifier, !(0 ... 4).contains(fitzModifier) { return false }
        if let color, color.count != 3 || !color.allSatisfy({ $0.isFinite && (0 ... 1).contains($0) }) { return false }
        return maximumOutputSize > 0 && maximumOutputSize <= LottieRenderXPCInterface.maximumJSONSize
    }
}
