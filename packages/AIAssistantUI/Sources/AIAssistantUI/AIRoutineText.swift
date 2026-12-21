import LocalAgent

enum AIRoutineText {
    private static func event(_ hook: LocalAgentHook) -> String {
        let count = hook.chats?.count ?? 0
        let chats: String?
        switch count {
        case 0: chats = nil
        case 1: chats = L.aiRoutine.editorControllerSingleChat(1)
        default: chats = L.aiRoutine.editorControllerChatCount(count)
        }
        let place = chats.map { L.aiRoutine.editorControllerInChat($0) } ?? ""
        let privatePlace = chats.map { L.aiRoutine.editorControllerInChat($0) } ?? L.aiRoutine.editorControllerInPrivateChat
        guard let event = hook.appEvent else {
            return hook.event
        }
        switch event {
        case .beforeSend: return L.aiRoutine.editorControllerBeforeYouSendAMessage + place
        case .beforeEdit: return L.aiRoutine.editorControllerBeforeYouEditAMessage + place
        case .beforeCaption: return L.aiRoutine.editorControllerBeforeYouSendACaption + place
        case .beforeStoryPost: return L.aiRoutine.editorControllerBeforeYouPostAStory
        case .beforePollSend: return L.aiRoutine.editorControllerBeforeYouSendAPoll + place
        case .messageReceived: return L.aiRoutine.editorControllerWhenAMessageArrives + privatePlace
        case .mentionReceived: return L.aiRoutine.editorControllerWhenSomeoneMentionsYou + place
        case .messageSent: return L.aiRoutine.editorControllerAfterYouSendAMessage + place
        case .chatOpened: return chats.map { L.aiRoutine.editorControllerWhenYouOpen($0) } ?? L.aiRoutine.editorControllerWhenYouOpenAChat
        case .linkOpened: return L.aiRoutine.editorControllerWhenYouOpenALink + place
        case .callEnded: return L.aiRoutine.editorControllerWhenACallEnds
        case .voiceReceived: return L.aiRoutine.editorControllerWhenAVoiceMessageArrives + privatePlace
        case .giftReceived: return L.aiRoutine.editorControllerWhenYouReceiveAGift
        case .memberJoined: return chats.map { L.aiRoutine.editorControllerWhenSomeoneJoins($0) } ?? L.aiRoutine.editorControllerWhenSomeoneJoinsAGroup
        case .downloadFinished: return L.aiRoutine.editorControllerWhenADownloadFinishes
        case .reactionReceived: return L.aiRoutine.editorControllerWhenSomeoneReactsToYourMessage + place
        case .storyPosted: return L.aiRoutine.editorControllerWhenYouPostAStory
        }
    }

    static func title(_ routine: LocalAgentRoutine) -> String {
        switch routine {
        case let .automation(automation):
            if automation.title.isEmpty {
                return L.aiRoutine.editorControllerRoutine
            }
            return automation.kind == .watch ? L.aiRoutine.editorControllerWatch(automation.title) : automation.title
        case let .hook(hook):
            return hook.title.isEmpty ? event(hook) : hook.title
        }
    }

}

extension LocalAgentRoutine {
    var key: String {
        switch self {
        case let .automation(automation):
            return "a\(automation.id)"
        case let .hook(hook):
            return "h\(hook.id)"
        }
    }

    var isHook: Bool {
        if case .hook = self {
            return true
        }
        return false
    }
}
