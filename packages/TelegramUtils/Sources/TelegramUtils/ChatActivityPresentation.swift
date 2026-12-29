import TelegramCore

public enum ChatActivityAnimation: Int { case none, text, uploading, recording, choosingSticker }

public struct ChatActivityPresentation {
    public let animation: ChatActivityAnimation, text: String, compactTitle: String?, fallbackText: String

    public static func resolve(_ activities: (EnginePeer.Id, [(EngineRawPeer, PeerInputActivity)]), includesCompactTitle: Bool = false) -> Self? {
        guard let firstActivity = activities.1.first?.1 else { return nil }
        if activities.1.count == 1 {
            let isDirect = activities.0.namespace == Namespaces.Peer.CloudUser || activities.0.namespace == Namespaces.Peer.SecretChat
            let (anim, text) = singleChatActivity(firstActivity, name: isDirect ? nil : activities.1[0].0.compactDisplayTitle)
            return Self(animation: anim, text: text, compactTitle: nil, fallbackText: singleChatActivity(firstActivity, name: nil).1)
        }
        var anim: ChatActivityAnimation = .text, fallback: PeerInputActivity = firstActivity
        let same: Bool = { if case .typingText = firstActivity { return false }; return activities.1.dropFirst().allSatisfy { $0.1 == firstActivity } }()
        let format: ((String, Int) -> String)?
        if same {
            switch firstActivity {
            case .recordingVoice: anim = .recording; format = L.peer.activityChatMultiRecordingAudio1
            case .uploadingFile: anim = .uploading; format = L.peer.activityChatMultiSendingFile1
            case .uploadingPhoto: anim = .uploading; format = L.peer.activityChatMultiSendingPhoto1
            case .uploadingVideo, .uploadingInstantVideo: anim = .uploading; format = L.peer.activityChatMultiSendingVideo1
            case .recordingInstantVideo: anim = .recording; format = L.peer.activityChatMultiRecordingVideo1
            case .choosingSticker: anim = .choosingSticker; format = L.peer.activityChatMultiChoosingSticker1
            case .playingGame: format = L.peer.activityChatMultiPlayingGame1
            default: fallback = .typingText; format = L.peer.activityChatMultiTypingText1
            }
        } else {
            fallback = .typingText; format = activities.1.count > 2 ? L.peer.activityChatMultiTypingText1 : nil
        }
        let first = activities.1[0].0, others = activities.1.count - 1
        let text = format?(first.displayTitle, others) ?? activities.1.map { $0.0.compactDisplayTitle }.joined(separator: ", ")
        let compact = (includesCompactTitle && first.compactDisplayTitle != first.displayTitle) ? format?(first.compactDisplayTitle, others) : nil
        return Self(animation: anim, text: text, compactTitle: compact, fallbackText: singleChatActivity(fallback, name: nil).1)
    }
}

private func singleChatActivity(_ activity: PeerInputActivity, name: String?) -> (ChatActivityAnimation, String) {
    switch activity {
    case .recordingVoice: return (.recording, name.map(L.peer.activityChatRecordingAudio) ?? L.peer.activityUserRecordingAudio)
    case .uploadingFile: return (.uploading, name.map(L.peer.activityChatSendingFile) ?? L.peer.activityUserSendingFile)
    case .uploadingVideo, .uploadingInstantVideo: return (.uploading, name.map(L.peer.activityChatSendingVideo) ?? L.peer.activityUserSendingVideo)
    case .uploadingPhoto: return (.uploading, name.map(L.peer.activityChatSendingPhoto) ?? L.peer.activityUserSendingPhoto)
    case .choosingSticker: return (.choosingSticker, name.map(L.peer.activityChatChoosingSticker) ?? L.peer.activityUserChoosingSticker)
    case let .seeingEmojiInteraction(e): return (.choosingSticker, name.map { L.peer.activityChatEnjoyingAnimations($0, e) } ?? L.peer.activityUserEnjoyingAnimations(e))
    case .recordingInstantVideo: return (.recording, name.map(L.peer.activityChatRecordingVideo) ?? L.peer.activityUserRecordingVideo)
    case .playingGame: return (.text, name.map(L.peer.activityChatPlayingGame) ?? L.peer.activityUserPlayingGame)
    default: return (.text, name.map(L.peer.activityChatTypingText) ?? L.peer.activityUserTypingText)
    }
}
