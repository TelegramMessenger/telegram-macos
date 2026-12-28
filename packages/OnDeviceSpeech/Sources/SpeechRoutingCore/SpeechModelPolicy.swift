import Foundation
import TelegramRust

package enum SpeechModelPolicy {
    package static func allowsDownload(connected: Bool, wifi: Bool, autoDownload: Bool, replacingInstalled: Bool, explicit: Bool) -> Bool {
        let req: [UInt8] = [connected ? 1 : 0, wifi ? 1 : 0, autoDownload ? 1 : 0, replacingInstalled ? 1 : 0, explicit ? 1 : 0]
        var out: [UInt8] = [0]
        return telegram_speech_routing_policy(0, req, 5, &out, 1) == TELEGRAM_RUST_DONE && out[0] == 1
    }

    package static func shouldRefresh(elapsedSinceAttempt: TimeInterval?, elapsedInProcess: TimeInterval?, cachedAge: TimeInterval,
                                      available: Bool, appUpdated: Bool, requested: Bool) -> Bool {
        var req: [UInt8] = [elapsedSinceAttempt != nil ? 1 : 0]; SpeechWire.putDouble(elapsedSinceAttempt ?? 0, to: &req)
        req.append(elapsedInProcess != nil ? 1 : 0); SpeechWire.putDouble(elapsedInProcess ?? 0, to: &req); SpeechWire.putDouble(cachedAge, to: &req)
        req.append((available ? 1 : 0) | (appUpdated ? 2 : 0) | (requested ? 4 : 0))
        var out: [UInt8] = [0]
        return telegram_speech_routing_policy(1, req, req.count, &out, 1) == TELEGRAM_RUST_DONE && out[0] == 1
    }
}
