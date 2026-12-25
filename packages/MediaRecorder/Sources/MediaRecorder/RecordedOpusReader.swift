#if canImport(OpusBinding)
import OpusBinding

public final class RecordedOpusReader {
    private let reader: OggOpusReader

    public init?(path: String) {
        guard let reader = OggOpusReader(path: path) else { return nil }
        self.reader = reader
    }

    public func read(_ samples: inout [Int16]) -> Int {
        Int(reader.read(&samples, bufSize: Int32(samples.count)))
    }
}
#else
import VoiceRecording

public final class RecordedOpusReader {
    private let reader: VoiceDecoder

    public init?(path: String) {
        guard let reader = OpusVoiceCodec().decoder(path: path) else { return nil }
        self.reader = reader
    }

    public func read(_ samples: inout [Int16]) -> Int {
        var bytes = [UInt8](repeating: 0, count: samples.count * 2)
        let count = reader.read(into: &bytes, samples: samples.count)
        for index in 0 ..< max(0, min(count, samples.count)) { samples[index] = Int16(truncatingIfNeeded: UInt16(bytes[index * 2]) | UInt16(bytes[index * 2 + 1]) << 8) }
        return count
    }
}
#endif
