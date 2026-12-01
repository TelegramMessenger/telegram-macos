import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentNetworkUsage: Equatable {
    public let categories: [String: (received: Int64, sent: Int64)]
    public let since: Int32?

    public init(categories: [String: (received: Int64, sent: Int64)], since: Int32?) {
        self.categories = categories
        self.since = since
    }

    public static func == (lhs: LocalAgentNetworkUsage, rhs: LocalAgentNetworkUsage) -> Bool {
        return lhs.since == rhs.since && lhs.categories.mapValues { [$0.received, $0.sent] } == rhs.categories.mapValues { [$0.received, $0.sent] }
    }

    var json: [String: Any] {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let received = categories.values.reduce(0) { $0 + $1.received }
        let sent = categories.values.reduce(0) { $0 + $1.sent }
        var object: [String: Any] = [
            "categories": categories.keys.sorted().map { key -> [String: Any] in
                let value = categories[key]!
                return ["category": key, "received_bytes": value.received, "sent_bytes": value.sent, "received": formatter.string(fromByteCount: value.received), "sent": formatter.string(fromByteCount: value.sent)]
            },
            "total_received": formatter.string(fromByteCount: received),
            "total_sent": formatter.string(fromByteCount: sent),
            "total_bytes": received + sent
        ]
        if let since, since > 0 {
            object["since"] = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(since)))
        }
        return object
    }
}

public protocol LocalAgentNetworkUsageEnvironment: AnyObject {
    func networkUsage() -> LocalAgentNetworkUsage?
    func resetNetworkUsage() -> String?
}

public extension LocalAgentNetworkUsageEnvironment {
    func networkUsage() -> LocalAgentNetworkUsage? {
        return nil
    }

    func resetNetworkUsage() -> String? {
        return "resetting network usage is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performNetworkUsage(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "network_usage" else {
            return nil
        }
        guard params["reset"] as? Bool == true else {
            guard let usage = environment.networkUsage() else {
                return .failure(.failed(L10n.networkUsageActionsUsageLoadFailed))
            }
            return .success(usage.json)
        }
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.networkUsageActionsResetNetworkUsageQuestion, text: L10n.networkUsageActionsResetCountersConfirmation, actionTitle: L10n.networkUsageActionsReset)).flatMap { () -> Result<Any, LocalAgentActionError> in
            if let error = self.environment.resetNetworkUsage() {
                return .failure(.failed(error))
            }
            return .success(["reset": true])
        }
    }
}

extension TelegramAgentEnvironment {
    private func networkStats(reset: ResetNetworkUsageStats) -> NetworkUsageStats? {
        return wait(accountNetworkUsageStats(account: context.account, reset: reset) |> take(1), timeout: 10)
    }

    func networkUsage() -> LocalAgentNetworkUsage? {
        guard let stats = networkStats(reset: []) else {
            return nil
        }
        let total: (NetworkUsageStatsConnectionsEntry) -> (received: Int64, sent: Int64) = {
            ($0.wifi.incoming + $0.cellular.incoming, $0.wifi.outgoing + $0.cellular.outgoing)
        }
        let categories: [String: (received: Int64, sent: Int64)] = [
            "messages": total(stats.generic),
            "photos": total(stats.image),
            "videos": total(stats.video),
            "music": total(stats.audio),
            "files": total(stats.file),
            "calls": total(stats.call),
            "stickers": total(stats.sticker),
            "voice_messages": total(stats.voiceMessage)
        ]
        let since = [stats.resetWifiTimestamp, stats.resetCellularTimestamp].filter { $0 > 0 }.min()
        return LocalAgentNetworkUsage(categories: categories, since: since)
    }

    func resetNetworkUsage() -> String? {
        return networkStats(reset: [.wifi, .cellular]) == nil ? L10n.networkUsageActionsResetTimedOut : nil
    }
}
