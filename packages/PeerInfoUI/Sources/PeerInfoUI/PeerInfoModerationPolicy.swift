import LoomApp
import TelegramCore
import TelegramTheme

enum PeerInfoModerationPolicy: PeerInfoPolicy { static let document = "peer.info.moderation" }

func peerInfoVerificationPrompt(_ peer: EngineRawPeer, removing: Bool, limit: Int) -> Value {
    PeerInfoModerationPolicy.resolve("verification", [
        "bot": .bool(peer.isBot), "channel": .bool(peer.isChannel), "supergroup": .bool(peer.isSupergroup),
        "removing": .bool(removing), "limit": .int(limit),
    ])
}
