
public enum MediaPlayerSeek {
    case none
    case start
    case automatic
    case timecode(Double)
}

public enum ChunkMediaPlayerActionAtEnd {
    case loop((() -> Void)?)
    case action(() -> Void)
    case loopDisablingSound(() -> Void)
    case stop
}
