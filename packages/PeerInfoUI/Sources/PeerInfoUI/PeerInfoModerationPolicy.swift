import InputDataUI
import LoomApp
import TelegramCore
import TelegramTheme

enum PeerInfoModerationPolicy: PeerInfoPolicy { static let document = "peer.info.moderation" }

func peerInfoVerificationLabels(_ peer: EnginePeer, removing: Bool) -> LoomRecord {
    let isBot = if case let .user(user) = peer { user.botInfo != nil } else { false }
    let isBroadcast: Bool? = if case let .channel(channel) = peer { if case .broadcast = channel.info { true } else { false } } else { nil }
    return PeerInfoModerationPolicy.record("verification", [
        "bot": .bool(isBot), "channel": .bool(isBroadcast == true), "supergroup": .bool(isBroadcast == false),
        "removing": .bool(removing),
    ])
}
