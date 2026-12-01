import Foundation
import Postbox
import TelegramCore
import TelegramContext

public enum AgentServiceHooks {
    public static var makeService: (any AccountContextProtocol, Peer) -> (any AgentService)? = { context, peer in
        guard agentApiIsAvailable, peer.isBot, peer.id.namespace == Namespaces.Peer.CloudUser,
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
        return isAgent ? TelegramAgentService(engine: context.engine) : nil
    }
}
