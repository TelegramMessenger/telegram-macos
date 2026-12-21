import Foundation
import TelegramCore

public final class PeerPresenceStatusManager {
    private let update: () -> Void
    private var timer: DispatchSourceTimer?

    public init(update: @escaping () -> Void) {
        self.update = update
    }

    deinit {
        timer?.cancel()
    }

    public func reset(presence: TelegramUserPresence, timeDifference: Int32) {
        let now = Int32(clamping: Int64(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970))
        let timeout = userPresenceStringRefreshTimeout(presence, timeDifference: timeDifference, relativeTo: now)
        guard timeout.isFinite else {
            timer?.cancel()
            timer = nil
            return
        }
        let deadline = DispatchTime.now() + timeout
        if let timer {
            timer.schedule(deadline: deadline)
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.timer?.cancel()
            self.timer = nil
            self.update()
        }
        self.timer = timer
        timer.schedule(deadline: deadline)
        timer.resume()
    }
}
