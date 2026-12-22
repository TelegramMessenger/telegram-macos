import LoomGeometry
import MediaPlayerCore

struct GalleryVideoLayout {
    let frame: LoomRect
    let gravity: VideoGravity

    static func entering(video: LoomRect, screenHeight: CGFloat) -> Self {
        let frame = LoomRect(x: video.minX, y: screenHeight - video.maxY, width: video.width, height: video.height)
        return Self(frame: frame, gravity: .resizeAspect)
    }

    static func restoring(video: LoomRect, screen: LoomRect, topInset: CGFloat) -> Self {
        let frame = LoomRect(x: screen.minX + video.minX, y: screen.minY + screen.height - video.maxY - topInset, width: video.width, height: video.height)
        return Self(frame: frame, gravity: .resizeAspectFill)
    }
}
