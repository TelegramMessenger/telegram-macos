import AppKit
import Foundation
import LoomNative
import MediaPlayer
import Postbox
import RangeSet
import SwiftSignalKit
import TelegramCore
import TelegramMediaPlayer
import MediaPlayerCore
import VideoPreload

public protocol UniversalVideoContentView: AnyObject {

    var duration: Double { get }

    var ready: Signal<Void, NoError> { get }
    var status: Signal<MediaPlayerStatus, NoError> { get }
    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> { get }

    func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition)

    func play()
    func pause()
    func togglePlayPause()
    func setSoundEnabled(_ value: Bool)
    func setVolume(_ value: Float)
    func seek(_ timestamp: Double)
    func seek(_ timestamp: Double, play: Bool)
    func seekFrame(_ timestamp: Double)
    func playOnceWithSound(playAndRecord: Bool, actionAtEnd: MediaPlayerActionAtEnd)
    func setActionAtEnd(_ value: MediaPlayerActionAtEnd)
    func setSoundMuted(soundMuted: Bool)
    func setBaseRate(_ baseRate: Double)
    func setVideoQuality(_ videoQuality: UniversalVideoContentVideoQuality)
    func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])?
    func addPlaybackCompleted(_ f: @escaping () -> Void) -> Int
    func removePlaybackCompleted(_ index: Int)

    func setVideoLayerGravity(_ gravity: AVLayerVideoGravity)
}

public extension UniversalVideoContentView {
    func seekFrame(_ timestamp: Double) {
        seek(timestamp)
    }
    func seek(_ timestamp: Double, play: Bool) {
        seek(timestamp)
        if play {
            self.play()
        }
    }
}
