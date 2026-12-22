import BoundedMemory
@_exported import CodeHighlightCore
import Foundation
import IOSurface

@objc public protocol CodeHighlightServiceXPC {
    func ping(reply: @escaping (Bool) -> Void)
    func attachBoard(_ board: IOSurface)
    func highlight(_ code: String, language: String, slot: Int32, reply: @escaping (Int32) -> Void)
    #if DEBUG
    @objc optional func bootstrapStatus(reply: @escaping (Data) -> Void)
    #endif
}

extension CodeHighlightLimits {
    public static let bundleName = "CodeHighlightService.xpc"
    public static let maximumQueued = 128
    public static let maximumPendingBytes = 8 * 1024 * 1024
    public static let watchdog: TimeInterval = 0.75
    public static let boardSlotIdle: UInt32 = 0
    public static let boardSlotBusy: UInt32 = 1
    public static let boardSlotCulprit: UInt32 = 2
    private static let boardHeaderBytes = 16

    public static func interface() -> NSXPCInterface {
        return NSXPCInterface(with: CodeHighlightServiceXPC.self)
    }

    public static func makeBoard() -> IOSurface? {
        guard let board = IOSurface(properties: [.width: 256, .height: 193, .bytesPerElement: 4, .bytesPerRow: 1024]), marker(board, slot: 0) != nil else { return nil }
        guard board.lock(options: [], seed: nil) == kIOReturnSuccess else { return nil }
        marker(board, slot: 0)?.value = 0
        board.unlock(options: [], seed: nil)
        return board
    }

    public struct Marker {
        fileprivate let word: BoardWord

        public var value: UInt32 {
            get { word.value }
            nonmutating set { word.value = newValue }
        }

        public func withCrashMarker<T>(_ body: () -> T) -> T {
            return word.withCrashMarker(body)
        }
    }

    public static func marker(_ board: IOSurface, slot: Int32) -> Marker? {
        guard slot == 0, board.planeCount == 0, board.allocationSize >= maximumReplyBytes + boardHeaderBytes,
              board.allocationSize <= maximumReplyBytes + 65536, let word = BoardWord(board, offset: 0) else { return nil }
        return Marker(word: word)
    }

    public static func writeReply(_ data: Data?, board: IOSurface) -> Int32 {
        guard marker(board, slot: 0) != nil, let data = data,
              data.count <= maximumReplyBytes, data.count % 12 == 0 else { return -1 }
        if !data.isEmpty {
            guard board.lock(options: [], seed: nil) == kIOReturnSuccess else { return -1 }
            defer { board.unlock(options: [], seed: nil) }
            guard SurfaceBytes.write(data, to: board, at: boardHeaderBytes) else { return -1 }
        }
        return Int32(data.count / 12)
    }

    public static func readReply(_ count: Int32, board: IOSurface) -> Data? {
        guard marker(board, slot: 0) != nil, let length = replyLength(count) else { return nil }
        guard board.lock(options: .readOnly, seed: nil) == kIOReturnSuccess else { return nil }
        defer { board.unlock(options: .readOnly, seed: nil) }
        return SurfaceBytes.copy(board, offset: boardHeaderBytes, count: length)
    }

    static func replyLength(_ count: Int32) -> Int? {
        guard count >= 0, count <= maximumSpans else { return nil }
        return Int(count) * 12
    }
}
