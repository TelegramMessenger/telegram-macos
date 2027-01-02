#if MEDIA_RECORDER_OPUS_PACKETS
import OpusPackets
#endif
import VoiceRecording

public func trimOpusFile(_ path: String, to outputPath: String, start: Double, end: Double) -> Bool {
    trimVoice(path, to: outputPath, start: start, end: end, codec: OggOpusVoiceCodec(packets: VoicePackets.codec))
}

public enum VoicePackets {
    #if MEDIA_RECORDER_OPUS_PACKETS
    public static var codec: OpusPacketCodec? = LibOpus()
    #else
    public static var codec: OpusPacketCodec?
    #endif
}
