import Foundation
import MediaPlayerCore
import Postbox

public enum APEntryId: Hashable {
    case message(Message)
    case id(AnyHashable)

    public func hash(into hasher: inout Hasher) {
        switch self {
        case let .message(message): hasher.combine(0); hasher.combine(message.stableId)
        case let .id(id): hasher.combine(1); hasher.combine(id)
        }
    }

    public static func == (lhs: APEntryId, rhs: APEntryId) -> Bool {
        switch (lhs, rhs) {
        case let (.message(l), .message(r)): return l.stableId == r.stableId
        case let (.id(l), .id(r)): return l == r
        default: return false
        }
    }
}

public enum APState: Equatable {
    case waiting
    case playing(current: TimeInterval, duration: TimeInterval, progress: TimeInterval)
    case paused(current: TimeInterval, duration: TimeInterval, progress: TimeInterval)
    case stoped
    case fetching(Float)
}

func apItemProgress(timestamp: Double, duration: Double) -> TimeInterval {
    guard duration.isFinite, duration > 0, timestamp.isFinite, (timestamp / duration).isFinite else { return 0 }
    return min(1, max(0, timestamp / duration))
}

func apItemStatusAfterSeek(_ status: MediaPlayerStatus, progress: TimeInterval) -> MediaPlayerStatus {
    MediaPlayerStatus(generationTimestamp: 0, duration: status.duration, dimensions: status.dimensions, timestamp: status.duration * progress, baseRate: status.baseRate, volume: status.volume, seekId: status.seekId, status: status.status)
}

extension MediaPlayerStatus {
    var audioState: APState {
        let fraction = apItemProgress(timestamp: timestamp, duration: duration)
        return status == .playing ? .playing(current: timestamp, duration: duration, progress: fraction) : .paused(current: timestamp, duration: duration, progress: fraction)
    }
}
