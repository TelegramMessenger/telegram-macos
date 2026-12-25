import Foundation
import MediaDecodeValidation
import MediaDecodeXPC
import MediaPlaybackNative

extension PortableMediaStream {
    func makeDecoder() -> PortableMediaDecoder { PlaybackMediaDecoder(self) }
}

final class PlaybackMediaDecoder: PortableMediaDecoder {
    private enum Command: UInt64 {
        case open = 1, provide, facts, frame, seek, close
    }

    private struct Reply {
        static let (missing, ended): (UInt64, UInt64) = (1, 2)
        let bytes: [UInt8]
        var status: UInt64 { UInt64(bitPattern: self[0]) }

        subscript(index: Int) -> Int64 {
            Int64(bitPattern: bytes[index * 8 ..< index * 8 + 8].reversed().reduce(0) { $0 << 8 | UInt64($1) })
        }
    }

    private unowned let stream: PortableMediaStream
    private let film: UInt64
    private var info: [Int64] = []
    private var color = MediaPlaneBuffer.Color()
    private var isFullRange = false

    init(_ stream: PortableMediaStream) { (self.stream, film) = (stream, UInt64(stream.token)) }

    func close() { _ = send(.close, []) }

    func start(ignoreEditList: Bool) -> MediaDecodeAnswer {
        if case .probe = stream.kind { return .init(.rejected) }
        guard !stream.audio, send(.open, Self.bytes(UInt64(stream.size)) + Self.bytes(ignoreEditList ? 1 : 0)) != nil, let facts = ask(.facts) else { return .init(.rejected) }
        let width = facts[1], height = facts[2]
        guard MediaDecodeLimits.validDimensions(width: Int(width), height: Int(height)) else { return .init(.rejected) }
        let pixels = (width + 63) / 64 * 64 * ((height + 63) / 64 * 64), surface = (width + 255) / 256 * 256 * ((height + 63) / 64 * 64) * 3 / 2 + 16384
        guard stream.reserve(pixels * 32 + facts[21] + min(stream.size, 16 << 20) + (4 << 20), output: 2 * surface) else { return .init(.busy) }
        (info, color) = (Self.info(facts), MediaPlaneBuffer.Color(matrix: facts[17], primaries: facts[18], transfer: facts[19]))
        isFullRange = facts[20] == 1
        return stream.picture == nil ? stream.opened(info) : next()
    }

    func next() -> MediaDecodeAnswer {
        guard let frame = ask(.frame) else { return .init(.rejected) }
        guard frame.status != Reply.ended else { return .init(stream.picture == nil ? .ended : .rejected) }
        guard let surface = MediaPlaneBuffer(format: isFullRange ? .fullRange : .videoRange, width: Int(frame[4]), height: Int(frame[5]), bytes: Array(frame.bytes[48...])),
              let timescale = Int32(exactly: frame[3]) else { return .init(.rejected) }
        surface.color = color
        return stream.show(surface, isFullRange: isFullRange, info: info, pts: frame[1], duration: frame[2], timescale: timescale)
    }

    func seek(_ value: Int64, timescale: Int32) -> Bool {
        guard value >= 0, timescale > 0, MediaDecodeLimits.acceptsTime(value: value, timescale: Int64(timescale)) else { return false }
        let (seconds, rest) = value.quotientAndRemainder(dividingBy: Int64(timescale))
        return ask(.seek, Self.bytes(UInt64(seconds * 1_000_000 + rest * 1_000_000 / Int64(timescale)))) != nil
    }

    private static func info(_ facts: Reply) -> [Int64] {
        let values = (4 ... 12).map { Double(facts[$0]) }, isFlat = values[2] == 0 && values[5] == 0 && facts[12] == 1 << 30
        let angle = atan2(values[1] / hypot(values[1], values[4]), values[0] / hypot(values[0], values[3]))
        let matrix = [0, 1, 3, 4, 6, 7].map { values[$0] / 65536 }
        let shown = [angle.isFinite ? angle : 0, Double(facts[13]) / Double(facts[14]), isFlat ? matrix[0] : .nan] + matrix.dropFirst()
        let rate = facts[16] > 0 ? Double(facts[15]) / Double(facts[16]) : 1.0 / 24
        return [facts[1], facts[2], 0, 0, facts[3], 1_000_000] + shown.map(MediaDecodeWire.word) + [1, MediaDecodeWire.word(rate)]
    }

    private static func bytes(_ value: UInt64) -> [UInt8] { (0 ..< 8).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }

    private func ask(_ command: Command, _ body: [UInt8] = []) -> Reply? {
        while let reply = send(command, body) {
            guard reply.status == Reply.missing else { return reply }
            guard provide(at: reply[1], min(Int(reply[2]), MediaDecodeNeed.maximumBytes)) else { return nil }
        }
        return nil
    }

    private func provide(at offset: Int64, _ count: Int) -> Bool {
        var part: [UInt8] = []
        while part.count < count {
            guard let bytes = stream.input(offset + Int64(part.count), count - part.count), !bytes.isEmpty else { return false }
            part += bytes
        }
        return send(.provide, Self.bytes(UInt64(offset)) + part) != nil
    }

    private func send(_ command: Command, _ body: [UInt8]) -> Reply? {
        let request = Self.bytes(command.rawValue) + Self.bytes(film) + body, count = Int(film_answer(request, request.count))
        guard count > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: count)
        return film_take(film, &bytes, count) ? Reply(bytes: bytes) : nil
    }
}
