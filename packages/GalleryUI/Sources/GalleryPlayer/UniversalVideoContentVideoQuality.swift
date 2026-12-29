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

public extension UniversalVideoContentView {
    func setVideoQuality(_ videoQuality: UniversalVideoContentVideoQuality) {}
    func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])? { nil }
}
