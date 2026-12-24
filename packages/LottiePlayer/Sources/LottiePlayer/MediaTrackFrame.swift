import MediaDecodeXPC

public enum MediaTrackFrameType {
    case video
    case audio
}

public final class MediaTrackFrame {
    public let type: MediaTrackFrameType
    public let sampleBuffer: MediaDecodeSampleBuffer
    public let resetDecoder: Bool
    public let decoded: Bool
    public let rotationAngle: Double
    public let positionSeconds: Double
    public let durationSeconds: Double
    public var endSeconds: Double { positionSeconds + durationSeconds }

    public init(type: MediaTrackFrameType, sampleBuffer: MediaDecodeSampleBuffer, resetDecoder: Bool, decoded: Bool, rotationAngle: Double = 0) {
        self.type = type
        self.sampleBuffer = sampleBuffer
        self.resetDecoder = resetDecoder
        self.decoded = decoded
        self.rotationAngle = rotationAngle
        let timing = MediaDecodeVideoSampleTiming.times(of: sampleBuffer)
        self.positionSeconds = timing?.position.seconds ?? 0
        self.durationSeconds = timing?.duration.seconds ?? 0
    }
}
