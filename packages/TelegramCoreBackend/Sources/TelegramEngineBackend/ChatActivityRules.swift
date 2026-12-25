import Postbox
import TelegramCore

package enum ChatActivityKind: Equatable {
    case typing, recordingVoice, recordingInstantVideo, uploadingFile, uploadingPhoto, uploadingVideo, choosingSticker, playingGame
    case seeingEmojiInteraction(String)

    package init(_ activity: PeerInputActivity) {
        switch activity {
        case .recordingVoice: self = .recordingVoice
        case .uploadingFile: self = .uploadingFile
        case .uploadingVideo: self = .uploadingVideo
        case .uploadingPhoto: self = .uploadingPhoto
        case .choosingSticker: self = .choosingSticker
        case let .seeingEmojiInteraction(emoji): self = .seeingEmojiInteraction(emoji)
        case .recordingInstantVideo: self = .recordingInstantVideo
        case .playingGame: self = .playingGame
        default: self = .typing
        }
    }
}

package struct ChatActivitySummary: Equatable {
    package enum Text: Equatable {
        case one(ChatActivityKind, name: String?)
        case several(ChatActivityKind, first: String, others: Int)
        case names(String)
    }

    package let text: Text, compactTitle: Text?, fallback: ChatActivityKind

    package init?(_ activities: [(Peer, PeerInputActivity)], in peerId: PeerId, includesCompactTitle: Bool, title: (Peer) -> String, compactTitle: (Peer) -> String) {
        guard let (first, activity) = activities.first else { return nil }
        let kind = ChatActivityKind(activity)
        if activities.count == 1 {
            let isDirect = peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.SecretChat
            (text, self.compactTitle, fallback) = (.one(kind, name: isDirect ? nil : compactTitle(first)), nil, kind)
            return
        }
        let isTyping = if case .typingText = activity { true } else { false }
        let same = !isTyping && activities.dropFirst().allSatisfy { $0.1 == activity }
        guard same || activities.count > 2 else {
            (text, self.compactTitle, fallback) = (.names(activities.map { compactTitle($0.0) }.joined(separator: ", ")), nil, .typing)
            return
        }
        if same, case .seeingEmojiInteraction = kind { fallback = .typing } else { fallback = same ? kind : .typing }
        let others = activities.count - 1, full = title(first), short = compactTitle(first)
        text = .several(fallback, first: full, others: others)
        self.compactTitle = includesCompactTitle && short != full ? .several(fallback, first: short, others: others) : nil
    }
}
