import COpusPackets
import VoiceRecording

public struct LibOpus: OpusPacketCodec {
    public init() {}

    public var version: String { String(cString: opus_packets_version()) }
    public func makeEncoder() -> OpusPacketEncoder? { opus_packet_encoder_create(Int32(voiceSampleRate), 30 * 1024).map(Encoder.init) }
    public func makeDecoder() -> OpusPacketDecoder? { opus_packet_decoder_create(Int32(voiceSampleRate)).map(Decoder.init) }
}

private final class Encoder: OpusPacketEncoder {
    private static let largestPacket = 1275 * 3 + 7
    private let state: OpaquePointer

    init(_ state: OpaquePointer) { self.state = state }
    deinit { opus_packet_encoder_free(state) }

    var lookahead: Int { Int(opus_packet_encoder_lookahead(state)) }

    func encode(_ samples: [Int16]) -> [UInt8]? {
        guard samples.count == voiceFrameSamples else { return nil }
        var packet = [UInt8](repeating: 0, count: Self.largestPacket)
        let size = opus_packet_encode(state, samples, Int32(samples.count), &packet, Int32(packet.count))
        return size > 0 ? Array(packet.prefix(Int(size))) : nil
    }

    func copy() -> OpusPacketEncoder? { opus_packet_encoder_copy(state).map(Encoder.init) }
}

private final class Decoder: OpusPacketDecoder {
    private static let largestFrame = 5760
    private let state: OpaquePointer

    init(_ state: OpaquePointer) { self.state = state }
    deinit { opus_packet_decoder_free(state) }

    func decode(_ packet: [UInt8]) -> [Int16]? {
        guard !packet.isEmpty, let size = Int32(exactly: packet.count) else { return nil }
        var samples = [Int16](repeating: 0, count: Self.largestFrame)
        let count = opus_packet_decode(state, packet, size, &samples, Int32(samples.count))
        return count > 0 ? Array(samples.prefix(Int(count))) : nil
    }
}
