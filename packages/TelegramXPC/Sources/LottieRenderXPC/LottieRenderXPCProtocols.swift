import LottieRenderCore
import BoundedMemory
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

public typealias LottieRenderXPCInterface = LottieRenderLimits

extension LottieRenderLimits {
    public static let bundleName = "LottieRenderService.xpc"
    public static let instanceLimitReached: Int64 = -1
    public static let maximumKeyPathLength = 1024
    public static let renderWatchdog: TimeInterval = 8.0
    public static let boardSlots = 4096
    public static let boardSlotBusy: UInt32 = 1
    public static let boardSlotIdle: UInt32 = 0
    public static let boardSlotCulprit: UInt32 = 2
    public static let untrackedSlot: Int32 = -1

    public static func service() -> NSXPCInterface {
        return NSXPCInterface(with: LottieRenderServiceXPC.self)
    }

    public static var maximumSurfaceBytes: Int {
        return max(maximumFrameBytes, batchByteBudget * Int(maximumBatchFrames)) + maximumRowBytes * 2
    }

    public static var boardBytes: Int {
        return boardSlots * MemoryLayout<UInt32>.size
    }

    public static func boardIndex(_ slot: Int32, board: IOSurface) -> Int? {
        guard board.planeCount == 0, slot >= 0, Int(slot) < min(boardSlots, board.allocationSize / MemoryLayout<UInt32>.size) else {
            return nil
        }
        return Int(slot)
    }

    public static func boardWord(_ board: IOSurface, slot: Int32) -> BoardWord? {
        guard let index = boardIndex(slot, board: board) else {
            return nil
        }
        return BoardWord(board, offset: index * MemoryLayout<UInt32>.size)
    }

    public static func readBoard(_ board: IOSurface, slot: Int32) -> UInt32 {
        guard let word = boardWord(board, slot: slot) else {
            return boardSlotIdle
        }
        board.lock(options: .readOnly, seed: nil)
        let value = word.value
        board.unlock(options: .readOnly, seed: nil)
        return value
    }

    public static func writeBoard(_ board: IOSurface, slot: Int32, value: UInt32) {
        guard let word = boardWord(board, slot: slot) else {
            return
        }
        board.lock(options: [], seed: nil)
        word.value = value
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

public typealias LottieRenderOptions = LottieRenderCore.LottieRenderOptions
