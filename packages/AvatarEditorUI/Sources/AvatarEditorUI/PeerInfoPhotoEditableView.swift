import Cocoa

public final class PeerInfoUpdatingPhotoState : Equatable {
    public let progress: Float
    public let cancel: () -> Void
    public let image: CGImage?
    public init(progress: Float, image: CGImage? = nil, cancel: @escaping () -> Void) {
        self.progress = progress
        self.cancel = cancel
        self.image = image
    }
    public func withUpdatedImage(_ image: CGImage) -> PeerInfoUpdatingPhotoState {
        return PeerInfoUpdatingPhotoState(progress: progress, image: image, cancel: self.cancel)
    }

    public func withUpdatedProgress(_ progress: Float) -> PeerInfoUpdatingPhotoState {
        return PeerInfoUpdatingPhotoState(progress: progress, image: self.image, cancel: self.cancel)
    }

    public static func == (lhs: PeerInfoUpdatingPhotoState, rhs: PeerInfoUpdatingPhotoState) -> Bool {
        return lhs.progress == rhs.progress && lhs.image == rhs.image
    }
}
