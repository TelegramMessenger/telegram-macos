import Postbox
import TelegramCore
import TelegramEngineBackend
import TelegramUtils

private extension ChatActivityKind {
    var animation: ChatActivityAnimation {
        switch self {
        case .recordingVoice, .recordingInstantVideo: .recording
        case .uploadingFile, .uploadingPhoto, .uploadingVideo: .uploading
        case .choosingSticker, .seeingEmojiInteraction: .choosingSticker
        case .playingGame, .typing: .text
        }
    }
}

private extension ChatActivitySummary.Text {
    var localized: String {
        switch self {
        case let .one(kind, name): Self.single(kind, name)
        case let .several(kind, first, others): Self.format(kind)(first, others)
        case let .names(names): names
        }
    }

    static func single(_ kind: ChatActivityKind, _ name: String?) -> String {
        switch kind {
        case .recordingVoice: name.map(L.peer.activityChatRecordingAudio) ?? L.peer.activityUserRecordingAudio
        case .uploadingFile: name.map(L.peer.activityChatSendingFile) ?? L.peer.activityUserSendingFile
        case .uploadingVideo: name.map(L.peer.activityChatSendingVideo) ?? L.peer.activityUserSendingVideo
        case .uploadingPhoto: name.map(L.peer.activityChatSendingPhoto) ?? L.peer.activityUserSendingPhoto
        case .choosingSticker: name.map(L.peer.activityChatChoosingSticker) ?? L.peer.activityUserChoosingSticker
        case let .seeingEmojiInteraction(emoji): name.map { L.peer.activityChatEnjoyingAnimations($0, emoji) } ?? L.peer.activityUserEnjoyingAnimations(emoji)
        case .recordingInstantVideo: name.map(L.peer.activityChatRecordingVideo) ?? L.peer.activityUserRecordingVideo
        case .playingGame: name.map(L.peer.activityChatPlayingGame) ?? L.peer.activityUserPlayingGame
        case .typing: name.map(L.peer.activityChatTypingText) ?? L.peer.activityUserTypingText
        }
    }

    static func format(_ kind: ChatActivityKind) -> (String, Int) -> String {
        switch kind {
        case .recordingVoice: L.peer.activityChatMultiRecordingAudio1
        case .uploadingFile: L.peer.activityChatMultiSendingFile1
        case .uploadingPhoto: L.peer.activityChatMultiSendingPhoto1
        case .uploadingVideo: L.peer.activityChatMultiSendingVideo1
        case .recordingInstantVideo: L.peer.activityChatMultiRecordingVideo1
        case .choosingSticker: L.peer.activityChatMultiChoosingSticker1
        case .playingGame: L.peer.activityChatMultiPlayingGame1
        case .typing, .seeingEmojiInteraction: L.peer.activityChatMultiTypingText1
        }
    }
}

public func resolveChatActivity(_ activities: (PeerId, [(Peer, PeerInputActivity)]), includesCompactTitle: Bool) -> ChatActivityPresentation? {
    ChatActivitySummary(activities.1, in: activities.0, includesCompactTitle: includesCompactTitle, title: { $0.displayTitle }, compactTitle: { $0.compactDisplayTitle }).map {
        let shown: ChatActivityKind = if case let .one(kind, _) = $0.text { kind } else { $0.fallback }
        return ChatActivityPresentation(animation: shown.animation, text: $0.text.localized, compactTitle: $0.compactTitle?.localized, fallbackText: ChatActivitySummary.Text.one($0.fallback, name: nil).localized)
    }
}
