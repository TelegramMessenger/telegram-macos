

import Foundation
import MediaPlayer
import SwiftSignalKit
import TelegramMediaPlayer
import RangeSet
import LoomNative
import Postbox
import TelegramCore
import AppKit

public enum UniversalVideoContentVideoQuality: Equatable {
    case auto
    case quality(Int)
}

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
public func isHLSVideo(file: TelegramMediaFile) -> Bool {
    for alternativeFile in file.alternativeRepresentations {
        if alternativeFile.mimeType == "application/x-mpegurl" {
            return true
        }
    }
    return false
}

public func shouldUseChunkedVideoPlayer(file: TelegramMediaFile) -> Bool {
    guard !isHLSVideo(file: file) else {
        return false
    }
    for attribute in file.attributes {
        if case let .Video(_, _, _, _, _, videoCodec) = attribute {
            return videoCodec == nil || videoCodec == "av1" || videoCodec == "av01"
        }
    }
    return false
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
