import Foundation
import PlatformServices

public enum MediaEncoders {
    public static func h264(_ configuration: PlatformH264EncoderConfiguration) -> PlatformH264Encoder? {
        Platform.current.makeH264Encoder(configuration) ?? MediaEncodePictures(configuration)
    }

    public static func aac(_ configuration: PlatformAACEncoderConfiguration) -> PlatformAACEncoder? {
        Platform.current.makeAACEncoder(configuration) ?? MediaEncodeSounds(configuration)
    }

    public static func video(_ configuration: PlatformVideoEncoderConfiguration) -> PlatformVideoEncoder? {
        #if os(Linux)
        return MediaEncodeVideo(configuration)
        #else
        return Platform.current.makeVideoEncoder(configuration) ?? MediaEncodeVideo(configuration)
        #endif
    }

    public static func movies(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.mediaDecode) }) -> PlatformMovieEncoders {
        PlatformMovieEncoders(picture: { MediaEncodePictures($0, service: service()) }, sound: { MediaEncodeSounds($0, service: service()) }, sample: { MediaEncodeSample(frame: $0, time: $1) })
    }
}

public final class MediaEncodeSample: PlatformVideoBuffer {
    public let frame: PlatformVideoFrame
    public let time: PlatformVideoTime
    public var presentationTime: Double { time.seconds }

    public init(frame: PlatformVideoFrame, time: PlatformVideoTime) { (self.frame, self.time) = (frame, time) }
}
