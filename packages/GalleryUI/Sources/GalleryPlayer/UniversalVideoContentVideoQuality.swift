import Foundation
import LoomUI
import RangeSet
import SwiftSignalKit
import MediaPlayerCore
import TelegramMedia

public protocol UniversalVideoContentView: GalleryMediaBackend {

    var view: MediaPlayerView { get }
    var duration: Double { get }

    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> { get }

    func setVideoQuality(_ videoQuality: UniversalVideoContentVideoQuality)
    func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])?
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
