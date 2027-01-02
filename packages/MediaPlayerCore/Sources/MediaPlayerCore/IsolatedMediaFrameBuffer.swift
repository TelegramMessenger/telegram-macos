import LottiePlayer

enum MediaTrackFrameResult {
    case noFrames
    case skipFrame
    case restoreState(frames: [MediaTrackFrame], atSeconds: Double, soft: Bool)
    case frame(MediaTrackFrame)
    case finished
}
