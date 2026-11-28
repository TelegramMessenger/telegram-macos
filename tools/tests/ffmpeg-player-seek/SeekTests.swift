import CoreMedia
import Foundation
import QuartzCore
import SwiftSignalKit
import XCTest

typealias DecodedMediaFrameSourceSeekResult = MediaFrameSourceSeekResult
typealias IsolatedMediaFrameSource = FFMpegMediaFrameSource
typealias DecodedMediaFrameSource = MediaFrameSource
typealias DecodedMediaPlaybackBuffers = MediaPlaybackBuffers
struct MediaFrameSourceSeekResult {}
enum MediaFrameSourceSeekError { case generic }
final class SeekResultObject {
    func with(_ f: (MediaFrameSourceSeekResult) -> Void) {}
}
protocol MediaFrameSource: AnyObject {
    func seek(timestamp: Double) -> Signal<SeekResultObject, MediaFrameSourceSeekError>
}
var seekStarts = 0
var seekDisposals = 0
final class FFMpegMediaFrameSource: MediaFrameSource {
    init(queue: Queue, postbox: Int, userLocation: Int, userContentType: Int, resourceReference: Int, tempFilePath: String?, limitedFileRange: Range<Int64>?, streamable: Bool, isSeekable: Bool, video: Bool, preferSoftwareDecoding: Bool, fetchAutomatically: Bool, resourceSize: Int64? = nil) {}
    func seek(timestamp: Double) -> Signal<SeekResultObject, MediaFrameSourceSeekError> {
        Signal { _ in
            seekStarts += 1
            return ActionDisposable { seekDisposals += 1 }
        }
    }
}
final class LocalMediaFrameSource: MediaFrameSource {
    let source: MediaFrameSource
    init(queue: Queue, source: MediaFrameSource) { self.source = source }
    func seek(timestamp: Double) -> Signal<SeekResultObject, MediaFrameSourceSeekError> { source.seek(timestamp: timestamp) }
}
final class VideoRenderer {
    var state: Int?
    func flush(removeImage: Bool) {}
}
final class Buffer { var duration: CMTime = .zero }
final class MediaPlaybackBuffers {
    var videoBuffer: Buffer?
    var audioBuffer: Buffer?
}
final class MediaPlayerControlTimebase {
    let timebase: CMTimebase
    let isAudio: Bool
    init(timebase: CMTimebase, isAudio: Bool) {
        self.timebase = timebase
        self.isAudio = isAudio
    }
}
struct MediaTrackFrame {}
final class AudioRenderer { func setRate(_ rate: Double) {} }
final class AudioRendererContext { let renderer = AudioRenderer() }

__TYPES__

final class MediaPlayerContext {
    let queue = Queue.mainQueue()
    let postbox = 0
    let userLocation = 0
    let userContentType = 0
    let resourceReference = 0
    let isolateDecoder = false
    let resourceSize: Int64? = nil
    let videoRenderer = VideoRenderer()
    let streamable = true
    let video = false
    let isSeekable = true
    let preferSoftwareDecoding = false
    var enableSound = true
    var baseRate: Double = 1
    var volume: Float = 1
    let fetchAutomatically = true
    var playAndRecord = false
    var seekId = 0
    var state: MediaPlayerState = .empty
    var audioRenderer: AudioRendererContext?
    var tickTimer: SwiftSignalKit.Timer?
    var lastStatusUpdateTimestamp: Double?
    let playerStatus = ValuePromise<MediaPlayerStatus>(MediaPlayerStatus(generationTimestamp: 0, duration: 0, dimensions: .zero, timestamp: 0, baseRate: 1, volume: 1, seekId: 0, status: .paused), ignoreRepeated: true)
    var stoppedAtEnd = false

    func seekingCompleted(seekResult: MediaFrameSourceSeekResult) {}

__METHODS__
}

final class SeekTests: XCTestCase {
    override func setUp() {
        super.setUp()
        seekStarts = 0
        seekDisposals = 0
    }

    func testSeekingAgainCancelsTheInFlightSeek() {
        let player = MediaPlayerContext()
        player.seek(timestamp: 10, action: .play)
        player.seek(timestamp: 20, action: .play)
        XCTAssertEqual(seekStarts, 2)
        XCTAssertEqual(seekDisposals, 1)
    }

    func testRepeatingTheSameSeekKeepsIt() {
        let player = MediaPlayerContext()
        player.seek(timestamp: 10, action: .play)
        player.seek(timestamp: 10, action: .pause)
        XCTAssertEqual(seekStarts, 1)
        XCTAssertEqual(seekDisposals, 0)
    }

    func testTogglingSoundWhileSeekingCancelsTheSeek() {
        let player = MediaPlayerContext()
        player.seek(timestamp: 10, action: .play)
        player.toggleSoundEnabled()
        XCTAssertEqual(seekStarts, 2)
        XCTAssertEqual(seekDisposals, 1)
    }

    func testContinuingWithoutSoundWhileSeekingCancelsTheSeek() {
        let player = MediaPlayerContext()
        player.seek(timestamp: 10, action: .play)
        player.continuePlayingWithoutSound()
        XCTAssertEqual(seekStarts, 2)
        XCTAssertEqual(seekDisposals, 1)
        XCTAssertFalse(player.enableSound)
    }
}
