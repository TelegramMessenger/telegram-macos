import Foundation
import LoomApp

struct PeerInfoUpdatingPhotoState: Equatable {
    var progress: Float
    var image: LoomPixelImage?
    let cancel: () -> Void

    static func == (lhs: PeerInfoUpdatingPhotoState, rhs: PeerInfoUpdatingPhotoState) -> Bool {
        return lhs.progress == rhs.progress && lhs.image == rhs.image
    }
}
