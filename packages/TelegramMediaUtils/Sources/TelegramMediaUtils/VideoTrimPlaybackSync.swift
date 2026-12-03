import Foundation
import AVFoundation

public final class VideoTrimPlaybackSync {
    private let time: () -> Double
    private let isActive: () -> Bool
    private let handler: (Bool, Double) -> Void
    private var observation: NSKeyValueObservation?

    public init(player: AVPlayer, time: @escaping () -> Double, isActive: @escaping () -> Bool, handler: @escaping (Bool, Double) -> Void) {
        self.time = time
        self.isActive = isActive
        self.handler = handler
        observation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            DispatchQueue.main.async {
                self?.handle(status)
            }
        }
    }

    public convenience init(player: AVPlayer, timeline: VideoTrimTimeline, time: @escaping () -> Double, isActive: @escaping () -> Bool) {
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
        observation?.invalidate()
    }

    func handle(_ status: AVPlayer.TimeControlStatus) {
        guard isActive() else {
            return
        }
        switch status {
        case .playing:
            handler(true, time())
        case .paused, .waitingToPlayAtSpecifiedRate:
            handler(false, time())
        @unknown default:
            break
        }
    }
}
