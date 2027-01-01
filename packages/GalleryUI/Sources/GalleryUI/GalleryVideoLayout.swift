import Foundation
import MediaPlayerCore

struct GalleryVideoLayout {
    let frame: CGRect
    let gravity: VideoGravity

    static func entering(video: CGRect, screenHeight: CGFloat) -> Self {
        let frame = CGRect(x: video.minX, y: screenHeight - video.maxY, width: video.width, height: video.height)
        return Self(frame: frame, gravity: .resizeAspect)
    }

    static func restoring(video: CGRect, screen: CGRect, topInset: CGFloat) -> Self {
        let frame = CGRect(x: screen.minX + video.minX, y: screen.minY + screen.height - video.maxY - topInset, width: video.width, height: video.height)
        return Self(frame: frame, gravity: .resizeAspectFill)
    }
}
