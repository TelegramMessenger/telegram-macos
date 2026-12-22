import Foundation

extension Data {
    mutating func put<T: FixedWidthInteger>(_ value: T) {
        for shift in stride(from: T.bitWidth - 8, through: 0, by: -8) {
            append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }

    mutating func take<T: FixedWidthInteger>() -> T? {
        let size = T.bitWidth / 8
        guard count >= size else { return nil }
        let value = prefix(size).reduce(T.zero) { ($0 << 8) | T(truncatingIfNeeded: $1) }
        self = dropFirst(size)
        return value
    }
}

package enum LottieOperation: CaseIterable {
    case open, setColor, render, close
}

package enum LottiePayload: Equatable {
    case open(input: Data, options: Data)
    case setColor(id: Int64, keyPath: String, red: Double, green: Double, blue: Double)
    case render(id: Int64, frame: Int32, count: Int32, step: Int32, width: Int32, height: Int32, bytesPerRow: Int32)
    case close(id: Int64)

    private typealias Limits = LottieRenderLimits

    package var batch: LottieFrameBatch? {
        guard case let .render(id, frame, count, step, width, height, stride) = self, id > 0 else { return nil }
        return LottieFrameBatch(frame: frame, count: count, step: step, width: width, height: height, bytesPerRow: stride)
    }

    private var isValid: Bool {
        switch self {
        case let .open(input, options):
            return !input.isEmpty && input.count <= Limits.maximumJSONSize && options.count <= Limits.maximumOptionsSize
        case let .setColor(id, keyPath, red, green, blue):
            return id > 0 && !keyPath.isEmpty && keyPath.utf8.count <= Limits.maximumKeyPathLength
                && red.isFinite && green.isFinite && blue.isFinite
        case .render:
            return batch.map { $0.byteCount <= LottieRenderReply.maximumFrameBytes } ?? false
        case let .close(id):
            return id > 0
        }
    }

    package func encode() -> (operation: LottieOperation, body: Data)? {
        guard isValid else { return nil }
        var body = Data()
        switch self {
        case let .open(input, options):
            body.put(UInt32(options.count))
            body.append(options)
            body.append(input)
            return (.open, body)
        case let .setColor(id, keyPath, red, green, blue):
            body.put(id)
            body.put(red.bitPattern)
            body.put(green.bitPattern)
            body.put(blue.bitPattern)
            body.append(contentsOf: keyPath.utf8)
            return (.setColor, body)
        case let .render(id, frame, count, step, width, height, stride):
            body.put(id)
            for value in [frame, count, step, width, height, stride] { body.put(value) }
            return (.render, body)
        case let .close(id):
            body.put(id)
            return (.close, body)
        }
    }

    package init?(_ operation: LottieOperation, body: Data) {
        var bytes = body
        switch operation {
        case .open:
            guard let size: UInt32 = bytes.take(), size <= Limits.maximumOptionsSize,
                  bytes.count > Int(size), bytes.count - Int(size) <= Limits.maximumJSONSize else { return nil }
            self = .open(input: bytes.dropFirst(Int(size)), options: bytes.prefix(Int(size)))
        case .setColor:
            guard let id: Int64 = bytes.take(), let r: UInt64 = bytes.take(),
                  let g: UInt64 = bytes.take(), let b: UInt64 = bytes.take(),
                  bytes.count <= Limits.maximumKeyPathLength, let path = String(data: bytes, encoding: .utf8) else { return nil }
            self = .setColor(id: id, keyPath: path, red: Double(bitPattern: r), green: Double(bitPattern: g), blue: Double(bitPattern: b))
        case .render:
            guard let id: Int64 = bytes.take(), let frame: Int32 = bytes.take(), let count: Int32 = bytes.take(),
                  let step: Int32 = bytes.take(), let width: Int32 = bytes.take(), let height: Int32 = bytes.take(),
                  let stride: Int32 = bytes.take(), bytes.isEmpty else { return nil }
            self = .render(id: id, frame: frame, count: count, step: step, width: width, height: height, bytesPerRow: stride)
        case .close:
            guard let id: Int64 = bytes.take(), bytes.isEmpty else { return nil }
            self = .close(id: id)
        }
        guard isValid else { return nil }
    }

    package func acceptsReply(_ body: Data) -> Bool {
        switch self {
        case .open:
            return isValid && LottieOpenReply(body) != nil
        case .setColor, .close:
            return isValid && body.isEmpty
        case .render:
            return batch.flatMap { LottieRenderReply(body, batch: $0) } != nil
        }
    }
}

package struct LottieOpenReply: Equatable {
    package let id: Int64
    package let start: Int32
    package let end: Int32
    package let fps: Int32

    package init?(id: Int64, start: Int32, end: Int32, fps: Int32) {
        guard id > 0, LottieRenderLimits.isValidTiming(start: start, end: end, fps: fps) else { return nil }
        self.id = id
        self.start = start
        self.end = end
        self.fps = fps
    }

    package init?(_ body: Data) {
        var bytes = body
        guard let id: Int64 = bytes.take(), let start: Int32 = bytes.take(), let end: Int32 = bytes.take(),
              let fps: Int32 = bytes.take(), bytes.isEmpty else { return nil }
        self.init(id: id, start: start, end: end, fps: fps)
    }

    package func encode() -> Data {
        var bytes = Data()
        bytes.put(id)
        bytes.put(start)
        bytes.put(end)
        bytes.put(fps)
        return bytes
    }
}
