import Foundation
import PlatformServices
import TelegramRust

package enum LottieOperation: UInt32, CaseIterable {
    case open = 1
    case render = 3
    case close = 4
    case warmUp = 7
    case identify = 9
    #if DEBUG
    case bootstrapStatus = 8
    #endif
}

public struct LottieColorValue: Hashable {
    public let keyPath: String
    public let red: Double
    public let green: Double
    public let blue: Double

    public init?(keyPath: String, red: Double, green: Double, blue: Double) {
        guard !keyPath.isEmpty, keyPath.utf8.count <= LottieRenderLimits.maximumKeyPathLength,
              red.isFinite, green.isFinite, blue.isFinite else { return nil }
        self.keyPath = keyPath
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }
}

package enum LottiePayload: Equatable {
    case open(input: Data, options: Data)
    case render(id: Int64, batch: LottieFrameBatch, colors: [LottieColorValue])
    case close(id: Int64)
    case warmUp
    case identify(Data)
    #if DEBUG
    case bootstrapStatus
    #endif

    package var operation: LottieOperation {
        switch self {
        case .open: return .open
        case .render: return .render
        case .close: return .close
        case .warmUp: return .warmUp
        case .identify: return .identify
        #if DEBUG
        case .bootstrapStatus: return .bootstrapStatus
        #endif
        }
    }

    package func encode() -> Data {
        var body = IsolatedWriter()
        switch self {
        case let .open(input, options):
            body.put(options)
            body.put(input)
        case let .render(id, batch, colors):
            body.put(id)
            for value in [batch.frame, batch.count, batch.step, batch.width, batch.height, batch.bytesPerRow] { body.put(value) }
            body.put(colors) { body, color in
                body.put(color.keyPath)
                for value in [color.red, color.green, color.blue] { body.put(value) }
            }
        case let .close(id):
            body.put(id)
        case let .identify(prefix): body.put(prefix)
        default:
            break
        }
        return body.data
    }
}

public struct LottieIsolatedAnimation: Hashable {
    package static let byteCount = 28
    public let id: Int64
    public let start: Int32
    public let end: Int32
    public let fps: Int32
    public let width: Int32
    public let height: Int32
    package let key: Int

    package init?(_ body: Data, key: Int = 0) {
        guard var row = LottieRow.reply(.open, body), let id = row.u64(), let start = row.u32(), let end = row.u32(),
              let fps = row.u32(), let width = row.u32(), let height = row.u32() else { return nil }
        self.id = Int64(bitPattern: id)
        self.start = Int32(bitPattern: start)
        self.end = Int32(bitPattern: end)
        self.fps = Int32(bitPattern: fps)
        self.width = Int32(bitPattern: width)
        self.height = Int32(bitPattern: height)
        self.key = key
    }
}

package enum LottieRenderReply {
    package static let timingBytes = 8
    package static let maximumFrameBytes = IsolatedFrame.maximumPayloadBytes - timingBytes

    package static func duration(_ body: Data, frameBytes: Int) -> TimeInterval? {
        var row = LottieRow.reply(.render, body, frameBytes: frameBytes)
        return row?.f64()
    }

    package static func frames(_ body: Data, batch: LottieFrameBatch) -> [Data] {
        let start = body.startIndex, size = batch.frameByteCount
        return (0 ..< Int(batch.count)).map { Data(body[start + $0 * size ..< start + ($0 + 1) * size]) }
    }
}

package enum LottieRow {
    private static func answer(_ rule: UInt8, _ operation: LottieOperation, _ numbers: [Int], _ part: Data) -> TelegramRustReader? {
        var input: [UInt8] = [rule, UInt8(operation.rawValue)]
        for number in numbers { input += stride(from: 56, through: 0, by: -8).map { UInt8(truncatingIfNeeded: number >> $0) } }
        input += stride(from: 24, through: 0, by: -8).map { UInt8(truncatingIfNeeded: part.count >> $0) }
        input += part
        return telegram_helper_rules(0, input, input.count).bytes.map { TelegramRustReader($0) }
    }

    package static func request(_ operation: LottieOperation, _ body: Data) -> TelegramRustReader? {
        guard operation == .open else { return answer(32, operation, [body.count], body) }
        let options = body.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        return answer(32, operation, [body.count], body.prefix(4) + body.dropFirst(4 + options).prefix(4))
    }

    static func reply(_ operation: LottieOperation, _ body: Data, frameBytes: Int = 0) -> TelegramRustReader? {
        answer(33, operation, [body.count, frameBytes], body.suffix(LottieIsolatedAnimation.byteCount))
    }

    package static func accepts(_ operation: LottieOperation, reply body: Data, request: Data) -> Bool {
        guard var row = Self.request(operation, request) else { return false }
        var frameBytes = 0
        if operation == .render {
            guard row.u64() != nil, row.u32() != nil, let count = row.u32(), row.u32() != nil, row.u32() != nil,
                  let height = row.u32(), let bytesPerRow = row.u32() else { return false }
            frameBytes = Int(count) * Int(height) * Int(bytesPerRow)
        }
        return reply(operation, body, frameBytes: frameBytes) != nil
    }
}
