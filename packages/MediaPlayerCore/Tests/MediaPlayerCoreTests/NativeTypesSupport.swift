import AVFoundation
import MediaDecodeXPC
import PlatformServices
import XCTest
@testable import MediaPlayerCore

extension MediaPlayerAudioRenderer {
    var audioTimebase: CMTimebase { clock.nativeClock as! CMTimebase }

    func flushBuffers(at time: CMTime, completion: @escaping () -> Void) {
        flushBuffers(at: time.seconds, completion: completion)
    }
}

func clipMessage(_ reply: MediaDecodeReply) -> IsolatedMessage? {
    guard reply.status == .frame else { return IsolatedMessage(reply.data) }
    var pixels: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    guard CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, attributes, &pixels) == kCVReturnSuccess,
          let pixels, let surface = CVPixelBufferGetIOSurface(pixels)?.takeUnretainedValue() else { return nil }
    return IsolatedMessage(reply.data, attachments: IsolatedAttachments(surfaces: [surface]))
}
