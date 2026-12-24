import PlatformServices

public final class VideoTrimPlaybackSync {
    private let time: () -> Double
    private let isActive: () -> Bool
    private let handler: (Bool, Double) -> Void
    private var observation: PlatformObservation?

    public init(player: AnyObject, time: @escaping () -> Double, isActive: @escaping () -> Bool, handler: @escaping (Bool, Double) -> Void) {
        self.time = time
        self.isActive = isActive
        self.handler = handler
        observation = Platform.current.mediaControls.observePlayback(player) { [weak self] status in
            self?.handle(status)
        }
    }

    public convenience init(player: AnyObject, timeline: VideoTrimTimeline, time: @escaping () -> Double, isActive: @escaping () -> Bool) {
        self.init(player: player, time: time, isActive: isActive, handler: { [weak timeline] playing, position in
            guard let timeline, !timeline.isInteracting else {
                return
            }
            if playing {
                timeline.play(from: position)
            } else {
                timeline.setPosition(position)
            }
        })
    }

    deinit {
        observation?.cancel()
    }

    func handle(_ status: PlatformPlaybackStatus) {
        if isActive() {
            handler(status == .playing, time())
        }
    }
}
