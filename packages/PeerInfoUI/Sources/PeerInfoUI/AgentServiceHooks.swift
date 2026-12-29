import Foundation
import TelegramCore
import TelegramContext
import TelegramEngineBackend

extension AgentSettingsContext {
    static func forProfile(_ context: any AccountContextProtocol, _ peer: EnginePeer) -> AgentSettingsContext? {
        guard agentApiIsAvailable, peer._asPeer().isBot, peer.id.namespace == Namespaces.Peer.CloudUser,
              let ids = context.appConfiguration.data?["agent_bot_ids"] as? [Any] else {
            return nil
        }
        let id = peer.id.id._internalGetInt64Value()
        let isAgent = ids.contains { value in
            if let value = value as? NSNumber {
                return value.int64Value == id
            } else if let value = value as? String {
                return Int64(value) == id
            }
            return false
        }
        guard isAgent else { return nil }
        return (context as? any LoomAppDataAccountProviding)?.loomAppData.agentSettings ?? context.engine.agent.settingsContext()
    }
}
