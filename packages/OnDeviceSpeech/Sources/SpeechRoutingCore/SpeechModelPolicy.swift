import Foundation

package enum SpeechModelPolicy {
    package static func allowsDownload(connected: Bool, wifi: Bool, autoDownload: Bool, replacingInstalled: Bool, explicit: Bool) -> Bool {
        guard connected else { return false }
        return explicit || (replacingInstalled ? wifi && autoDownload : autoDownload)
    }

    package static func shouldRefresh(elapsedSinceAttempt: TimeInterval?, elapsedInProcess: TimeInterval?, cachedAge: TimeInterval,
                                      available: Bool, appUpdated: Bool, requested: Bool) -> Bool {
        guard (elapsedSinceAttempt ?? .infinity) >= 60 else { return false }
        if requested { return true }
        let interval: TimeInterval = available ? 86_400 : 3_600
        if let elapsed = elapsedInProcess { return elapsed >= interval }
        return appUpdated || cachedAge >= interval
    }
}
