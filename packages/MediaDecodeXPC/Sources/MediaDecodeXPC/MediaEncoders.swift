import Foundation
import PlatformServices

public enum MediaEncoders {
    public static func h264(_ configuration: PlatformH264EncoderConfiguration, isCancelled: (() -> Bool)? = nil) -> PlatformH264Encoder? {
        Platform.current.makeH264Encoder(configuration) ?? MediaEncodePictures(configuration, isCancelled: isCancelled)
    }

    public static func aac(_ configuration: PlatformAACEncoderConfiguration, isCancelled: (() -> Bool)? = nil) -> PlatformAACEncoder? {
        Platform.current.makeAACEncoder(configuration) ?? MediaEncodeSounds(configuration, isCancelled: isCancelled)
    }

    public static func video(_ configuration: PlatformVideoEncoderConfiguration) -> PlatformVideoEncoder? {
        Platform.current.makeVideoEncoder(configuration) ?? MediaEncodeVideo(configuration)
    }

    public static func movies(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.mediaDecode) }, isCancelled: (() -> Bool)? = nil) -> PlatformMovieEncoders {
        PlatformMovieEncoders(picture: { MediaEncodePictures($0, service: service(), isCancelled: isCancelled) },
                              sound: { MediaEncodeSounds($0, service: service(), isCancelled: isCancelled) },
                              forExport: isCancelled == nil ? { movies(service: service, isCancelled: $0) } : nil, sample: MediaEncodeSample.init)
    }
}

public final class MediaEncodeSample: PlatformVideoBuffer {
    public let frame: PlatformVideoFrame
    public let time: PlatformVideoTime
    public var presentationTime: Double { time.seconds }

    public init(frame: PlatformVideoFrame, time: PlatformVideoTime) { (self.frame, self.time) = (frame, time) }
}
