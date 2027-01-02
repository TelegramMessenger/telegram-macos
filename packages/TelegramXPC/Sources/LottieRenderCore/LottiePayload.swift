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

    func validatesOpen(_ request: Data) -> Bool {
        guard request.count >= 8, request.count <= 8 + LottieRenderLimits.maximumOptionsSize + LottieRenderLimits.maximumJSONSize else { return false }
        let count = request.prefix(4).reduce(0) { $0 << 8 | Int($1) }, header = Array(request.dropFirst(4 + count).prefix(4))
        var unused: UInt8 = 0
        return telegram_lottie_open_validate(UInt64(request.count) << 32 | UInt64(count), header, header.count, &unused, 0) == TELEGRAM_RUST_DONE
    }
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

    private typealias Limits = LottieRenderLimits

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

    private var isValid: Bool {
        switch self {
        case let .open(input, options):
            return !input.isEmpty && input.count <= Limits.maximumJSONSize && options.count <= Limits.maximumOptionsSize
        case let .render(id, batch, colors):
            return id > 0 && colors.count <= Limits.maximumColors && batch.byteCount <= LottieRenderReply.maximumFrameBytes
        case let .close(id):
            return id > 0
        case let .identify(prefix): return (1 ... 16).contains(prefix.count)
        default:
            return true
        }
    }

    package func encode() -> Data? {
        guard isValid else { return nil }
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

    package init?(_ operation: LottieOperation, body: Data) {
        guard let payload = IsolatedReader.read(body, { try Self.read(operation, &$0) }), payload.isValid else { return nil }
        self = payload
    }

    private static func read(_ operation: LottieOperation, _ body: inout IsolatedReader) throws -> LottiePayload {
        switch operation {
        case .open:
            let options = try body.bytes(maximum: Limits.maximumOptionsSize)
            return .open(input: try body.bytes(maximum: Limits.maximumJSONSize), options: options)
        case .render:
            let id: Int64 = try body.integer()
            let frame: Int32 = try body.integer()
            let count: Int32 = try body.integer()
            let step: Int32 = try body.integer()
            let width: Int32 = try body.integer()
            let height: Int32 = try body.integer()
            let bytesPerRow: Int32 = try body.integer()
            guard let batch = LottieFrameBatch(frame: frame, count: count, step: step, width: width, height: height, bytesPerRow: bytesPerRow) else {
                throw IsolatedFailureCode.malformedInput
            }
            let colors = try body.array(maximum: Limits.maximumColors) { body -> LottieColorValue in
                let keyPath = try body.string(maximum: Limits.maximumKeyPathLength)
                guard let color = LottieColorValue(keyPath: keyPath, red: try body.double(), green: try body.double(), blue: try body.double()) else {
                    throw IsolatedFailureCode.malformedInput
                }
                return color
            }
            return .render(id: id, batch: batch, colors: colors)
        case .close:
            return .close(id: try body.integer())
        case .warmUp: return .warmUp
        case .identify: return .identify(try body.bytes(maximum: 16))
        #if DEBUG
        case .bootstrapStatus:
            return .bootstrapStatus
        #endif
        }
    }
    package func acceptsReply(_ body: Data) -> Bool {
        switch self {
        case .open: return LottieIsolatedAnimation(body) != nil
        case let .render(_, batch, _): return LottieRenderReply.duration(body, frameBytes: batch.byteCount) != nil
        case .close, .warmUp: return body.isEmpty
        case .identify: return body.count == 1 && body.first.map { $0 < FrameSourceKind.auto.rawValue } == true
        #if DEBUG
        case .bootstrapStatus: return true
        #endif
        }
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

    package init?(id: Int64, start: Int32, end: Int32, fps: Int32, width: Int32, height: Int32, key: Int = 0) {
        guard id > 0, LottieRenderLimits.isValidTiming(start: start, end: end, fps: fps),
              LottieRenderLimits.isValidDimensions(width: width, height: height) else { return nil }
        self.id = id
        self.start = start
        self.end = end
        self.fps = fps
        self.width = width
        self.height = height
        self.key = key
    }

    package init?(_ body: Data, key: Int = 0) {
        guard body.count == Self.byteCount, let reply = IsolatedReader.read(body, { body in
            Self(id: try body.integer(), start: try body.integer(), end: try body.integer(), fps: try body.integer(),
                 width: try body.integer(), height: try body.integer(), key: key)
        }) ?? nil else { return nil }
        self = reply
    }

    package func encode() -> Data {
        var body = IsolatedWriter()
        body.put(id)
        for value in [start, end, fps, width, height] { body.put(value) }
        return body.data
    }
}

package enum LottieRenderReply {
    package static let timingBytes = 8
    package static let maximumFrameBytes = IsolatedFrame.maximumPayloadBytes - timingBytes
    static let longestRender = LottieRenderLimits.renderWatchdog * 2

    package static func duration(_ body: Data, frameBytes: Int) -> TimeInterval? {
        guard body.count == frameBytes + timingBytes else { return nil }
        return IsolatedReader.read(body.suffix(timingBytes)) { Double(try $0.integer(in: 0 ... UInt64(longestRender * 1e9))) / 1e9 }
    }

    package static func frames(_ body: Data, batch: LottieFrameBatch) -> [Data] {
        let start = body.startIndex, size = batch.frameByteCount
        return (0 ..< Int(batch.count)).map { Data(body[start + $0 * size ..< start + ($0 + 1) * size]) }
    }

    package static func encode(_ frames: Data, duration: TimeInterval) -> Data {
        frames + IsolatedWriter.write { $0.put(UInt64(min(max(duration, 0), longestRender) * 1e9)) }
    }
}
