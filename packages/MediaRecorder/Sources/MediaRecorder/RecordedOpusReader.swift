import VoiceRecording

public final class RecordedOpusReader {
    private let reader: OggOpusVoiceDecoder

    public init?(path: String) {
        guard let reader = OggOpusVoiceCodec(packets: VoicePackets.codec).decoder(path: path) else { return nil }
        self.reader = reader
    }

    public func read(_ samples: inout [Int16]) -> Int { reader.read(&samples) }
}
