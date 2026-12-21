import AVFoundation
import Foundation
import LoomAppKit
import RangeSet
import SwiftSignalKit
import MediaPlayerCore
import TelegramMedia

public protocol UniversalVideoContentView: AnyObject {

    var duration: Double { get }

    var status: Signal<MediaPlayerStatus, NoError> { get }
    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> { get }

    func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition)

    func play()
    func pause()
    func togglePlayPause()
    func setVolume(_ value: Float)
    func seek(_ timestamp: Double)
    func seek(_ timestamp: Double, play: Bool)
    func setActionAtEnd(_ value: MediaPlayerActionAtEnd)
    func setBaseRate(_ baseRate: Double)
    func setVideoQuality(_ videoQuality: UniversalVideoContentVideoQuality)
    func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])?
    func setVideoLayerGravity(_ gravity: AVLayerVideoGravity)
}

extension MediaPlayerActionAtEnd {
    var chunkAction: ChunkMediaPlayerActionAtEnd {
        switch self {
        case let .loop(f): return .loop(f)
        case let .action(f): return .action(f)
        case let .loopDisablingSound(f): return .loopDisablingSound(f)
        case .stop: return .stop
        }
    }
}

public extension UniversalVideoContentView {
    func setVideoQuality(_ videoQuality: UniversalVideoContentVideoQuality) {}
    func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])? { nil }
}
