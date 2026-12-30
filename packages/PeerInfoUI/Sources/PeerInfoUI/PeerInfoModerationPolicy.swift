import InputDataUI
import TelegramCore
import TelegramTheme

enum PeerInfoModerationPolicy: PeerInfoPolicy { static let document = "peer.info.moderation" }

struct PeerInfoVerificationPresentation {
    let title: String
    let info: String
    let ok: String
    let hasDescriptionField: Bool
}

func peerInfoVerificationLabels(_ peer: EnginePeer, removing: Bool) -> PeerInfoVerificationPresentation {
    let isBot = if case let .user(user) = peer { user.botInfo != nil } else { false }
    let isBroadcast: Bool? = if case let .channel(channel) = peer { if case .broadcast = channel.info { true } else { false } } else { nil }
    let presentation = PeerInfoModerationPolicy.record("verification", [
        "bot": .bool(isBot), "channel": .bool(isBroadcast == true), "supergroup": .bool(isBroadcast == false),
        "removing": .bool(removing),
    ])
    return PeerInfoVerificationPresentation(title: presentation["title"]?.asString ?? "", info: presentation["info"]?.asString ?? "",
                                            ok: presentation["ok"]?.asString ?? "", hasDescriptionField: presentation["descriptionField"] == .bool(true))
}
