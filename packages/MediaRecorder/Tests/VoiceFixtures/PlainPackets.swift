import VoiceRecording

public struct PlainPackets: OpusPacketCodec {
    public let version = "libopus 1.6.1"

    public init() {}
    public func makeEncoder() -> OpusPacketEncoder? { PlainPacketEncoder([Int16](repeating: 0, count: 312)) }
    public func makeDecoder() -> OpusPacketDecoder? { PlainPacketDecoder() }
}

private final class PlainPacketEncoder: OpusPacketEncoder {
    let lookahead = 312
    private var held: [Int16]

    init(_ held: [Int16]) { self.held = held }

    func encode(_ samples: [Int16]) -> [UInt8]? {
        let all = held + samples
        held = Array(all.suffix(lookahead))
        return all.prefix(samples.count).flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
    }

    func copy() -> OpusPacketEncoder? { PlainPacketEncoder(held) }
}

private final class PlainPacketDecoder: OpusPacketDecoder {
    func decode(_ packet: [UInt8]) -> [Int16]? {
        packet.count == 1920 ? stride(from: 0, to: packet.count, by: 2).map { Int16(bitPattern: UInt16(packet[$0]) | UInt16(packet[$0 + 1]) << 8) } : nil
    }
}
