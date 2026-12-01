import Foundation
import CoreMedia
import FFMpegBinding

public enum MediaLabBetaSource {
    public static func audio(path: String) -> MediaLabBetaAudio {
        MediaLabBetaAudio(path: path)
    }
}

public final class MediaLabBetaAudio {
    private let format = FFMpegAVFormatContext()
    private var decoder: FFMpegAudioFrameDecoder?
    private var stream: Int32 = -1
    private var timebase = CMTime(value: 1, timescale: 48000)
    private var duration = CMTime(value: 1, timescale: 50)
    public var hasStream: Bool { decoder != nil }

    init(path: String) {
        let _ = FFMpegMediaFrameSourceContextHelpers.registerFFMpegGlobals
        guard format.openInput(withDirectFilePath: path), format.findStreamInfo() else { return }
        for candidate in format.streamIndices(for: FFMpegAVFormatStreamTypeAudio) {
            let index = candidate.int32Value
            guard let codec = FFMpegAVCodec.find(forId: format.codecId(atStreamIndex: index), preferHardwareAccelerationCapable: false) else { continue }
            let context = FFMpegAVCodecContext(codec: codec)
            guard format.codecParams(atStreamIndex: index, to: context), context.open() else { continue }
            let timing = format.fpsAndTimebase(forStreamIndex: index, defaultTimeBase: CMTime(value: 1, timescale: 40000))
            timebase = timing.timebase
            duration = timing.fps
            stream = index
            decoder = FFMpegAudioFrameDecoder(codecContext: context)
            format.seekFrame(forStreamIndex: index, pts: 0, positionOnKeyframe: true)
            break
        }
    }

    public func readSampleBuffer() -> CMSampleBuffer? {
        guard let decoder = decoder else { return nil }
        if let queued = decoder.takeQueuedFrame() { return queued.sampleBuffer }
        while true {
            let packet = FFMpegPacket()
            guard format.readFrame(into: packet) else { return decoder.takeRemainingFrame()?.sampleBuffer }
            if packet.streamIndex != stream { continue }
            let frame = MediaTrackDecodableFrame(type: .audio, packet: packet, pts: CMTime(value: packet.pts, timescale: timebase.timescale), dts: CMTime(value: packet.dts, timescale: timebase.timescale), duration: ffmpegPacketDuration(packet.duration, timebase: timebase) ?? duration)
            if decoder.send(frame: frame), let decoded = decoder.decode() { return decoded.sampleBuffer }
        }
    }
}
