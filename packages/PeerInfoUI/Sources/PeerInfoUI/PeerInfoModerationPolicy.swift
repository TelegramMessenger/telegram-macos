import LoomCore
import Postbox
import TelegramTheme

enum PeerInfoModerationPolicy {
    static func resolve(_ action: String, _ input: LoomRecord) -> Value {
        PeerInfoStructure.resolve(action, .record(input), document: "peer.info.moderation", environment: PeerInfoPresentationLocalization.shared)
    }

    static func record(_ action: String, _ input: LoomRecord) -> LoomRecord {
        guard case let .record(fields) = resolve(action, input) else { return [:] }
        return fields
    }
}

struct PeerInfoVerificationPresentation {
    let title: String
    let info: String
    let ok: String
    let hasDescriptionField: Bool
}

func peerInfoVerificationLabels(_ peer: Peer, removing: Bool) -> PeerInfoVerificationPresentation {
    let presentation = PeerInfoModerationPolicy.record("verification", [
        "bot": .bool(peer.isBot), "channel": .bool(peer.isChannel), "supergroup": .bool(peer.isSupergroup),
        "removing": .bool(removing),
    ])
    return PeerInfoVerificationPresentation(title: presentation["title"]?.asString ?? "", info: presentation["info"]?.asString ?? "",
                                            ok: presentation["ok"]?.asString ?? "", hasDescriptionField: presentation["descriptionField"] == .bool(true))
}
