import AVFoundation
import MediaDecodeXPC
import XCTest
@testable import MediaPlayerCore

extension MediaPlayerAudioRenderer {
    var audioTimebase: CMTimebase { clock.nativeClock as! CMTimebase }

    func flushBuffers(at time: CMTime, completion: @escaping () -> Void) {
        flushBuffers(at: time.seconds, completion: completion)
    }
}

extension MediaPlayerSurface {
    var sampleLayer: AVSampleBufferDisplayLayer? { videoLayer as? AVSampleBufferDisplayLayer }
}

extension MediaPlayerView {
    var sampleLayer: AVSampleBufferDisplayLayer? { videoLayer as? AVSampleBufferDisplayLayer }
}
