import Foundation
#if canImport(OpusBinding)
import OpusBinding
#elseif MEDIA_RECORDER_OPUS_PACKETS
import OpusPackets
#endif
import VoiceRecording

public func trimOpusFile(_ path: String, to outputPath: String, start: Double, end: Double) -> Bool {
    return trimVoice(path, to: outputPath, start: start, end: end, codec: OpusVoiceCodec())
}

#if canImport(OpusBinding)
struct OpusVoiceCodec: VoiceCodec {
    func encoder(into file: VoiceFile) -> VoiceEncoder? {
        let writer = TGOggOpusWriter()
        return writer.begin(with: DataItem(file)) ? OpusVoiceEncoder(writer, file: file) : nil
    }

    func encoder(continuing file: VoiceFile) -> VoiceEncoder? {
        let writer = TGOggOpusWriter()
        return writer.beginAppend(with: DataItem(file)) ? OpusVoiceEncoder(writer, file: file) : nil
    }

    func decoder(path: String) -> VoiceDecoder? {
        return OggOpusReader(path: path).map(OpusVoiceDecoder.init)
    }
}

private final class OpusVoiceEncoder: VoiceEncoder {
    private let writer: TGOggOpusWriter
    private let file: VoiceFile
    private var state: [AnyHashable : Any]?

    init(_ writer: TGOggOpusWriter, file: VoiceFile) {
        self.writer = writer
        self.file = file
    }

    var duration: Double {
        return writer.encodedDuration()
    }

    func write(_ packet: [UInt8]) -> Bool {
        var packet = packet
        return writer.writeFrame(&packet, frameByteCount: UInt(packet.count))
    }

    func finish() -> Bool {
        return writer.writeFrame(nil, frameByteCount: 0)
    }

    func flush() {
        _ = writer.pause()
    }

    func pause() -> Bool {
        let state = writer.pause()
        self.state = state
        return !state.isEmpty
    }

    func resume() -> Bool {
        guard let state else { return true }
        guard writer.resume(with: DataItem(file), encoderState: state) else { return false }
        self.state = nil
        return true
    }

    func finishedCopy(at path: String) -> Bool {
        guard let state else { return false }
        let copy = VoiceFile(path: path, data: file.data)
        do {
            try copy.data.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        } catch {
            return false
        }
        if state["finished"] as? Bool == true {
            return true
        }
        let writer = TGOggOpusWriter()
        return writer.resume(with: DataItem(copy), encoderState: state) && writer.writeFrame(nil, frameByteCount: 0)
    }
}

private final class OpusVoiceDecoder: VoiceDecoder {
    private let reader: OggOpusReader

    init(_ reader: OggOpusReader) {
        self.reader = reader
    }

    func read(into buffer: inout [UInt8], samples: Int) -> Int {
        return Int(reader.read(&buffer, bufSize: Int32(samples)))
    }
}
#else
public enum VoicePackets {
    #if MEDIA_RECORDER_OPUS_PACKETS
    public static var codec: OpusPacketCodec? = LibOpus()
    #else
    public static var codec: OpusPacketCodec?
    #endif
}

struct OpusVoiceCodec: VoiceCodec {
    private let codec = VoicePackets.codec.map { OggOpusVoiceCodec(packets: $0) }

    func encoder(into file: VoiceFile) -> VoiceEncoder? { codec?.encoder(into: file) }
    func encoder(continuing file: VoiceFile) -> VoiceEncoder? { codec?.encoder(continuing: file) }
    func decoder(path: String) -> VoiceDecoder? { codec?.decoder(path: path) }
}
#endif
