import Cocoa
import Localization
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import LocalAgent

enum AIRoutineText {
    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func every(_ minutes: Int) -> String {
        if minutes <= 0 {
            return L.aiRoutine.editorControllerOnce
        }
        if minutes % 10080 == 0 {
            return minutes == 10080 ? L.aiRoutine.editorControllerEveryWeek : L.aiRoutine.editorControllerEveryWeeks(minutes / 10080)
        }
        if minutes % 1440 == 0 {
            return minutes == 1440 ? L.aiRoutine.editorControllerEveryDay : L.aiRoutine.editorControllerEveryDays(minutes / 1440)
        }
        if minutes % 60 == 0 {
            return minutes == 60 ? L.aiRoutine.editorControllerEveryHour : L.aiRoutine.editorControllerEveryHours(minutes / 60)
        }
        return minutes == 1 ? L.aiRoutine.editorControllerEveryMinute : L.aiRoutine.editorControllerEveryMinutes(minutes)
    }

    static func chats(_ ids: [Int64]?, titles: [Int64: String]) -> String? {
        guard let ids, !ids.isEmpty else {
            return nil
        }
        if ids.count == 1 {
            return titles[ids[0]] ?? L.aiRoutine.editorControllerSingleChat(1)
        }
        if ids.count == 2, let first = titles[ids[0]], let second = titles[ids[1]] {
            return L.aiRoutine.editorControllerTwoChats(first, second)
        }
        return L.aiRoutine.editorControllerChatCount(ids.count)
    }

    static func event(_ hook: LocalAgentHook, titles: [Int64: String]) -> String {
        let chats = AIRoutineText.chats(hook.chats, titles: titles)
        let place = chats.map { L.aiRoutine.editorControllerInChat($0) } ?? ""
        let privatePlace = chats.map { L.aiRoutine.editorControllerInChat($0) } ?? L.aiRoutine.editorControllerInPrivateChat
        guard let event = hook.appEvent else {
            return hook.event
        }
        switch event {
        case .beforeSend:
            return L.aiRoutine.editorControllerBeforeYouSendAMessage + place
        case .beforeEdit:
            return L.aiRoutine.editorControllerBeforeYouEditAMessage + place
        case .beforeCaption:
            return L.aiRoutine.editorControllerBeforeYouSendACaption + place
        case .beforeStoryPost:
            return L.aiRoutine.editorControllerBeforeYouPostAStory
        case .beforePollSend:
            return L.aiRoutine.editorControllerBeforeYouSendAPoll + place
        case .messageReceived:
            return L.aiRoutine.editorControllerWhenAMessageArrives + privatePlace
        case .mentionReceived:
            return L.aiRoutine.editorControllerWhenSomeoneMentionsYou + place
        case .messageSent:
            return L.aiRoutine.editorControllerAfterYouSendAMessage + place
        case .chatOpened:
            return chats.map { L.aiRoutine.editorControllerWhenYouOpen($0) } ?? L.aiRoutine.editorControllerWhenYouOpenAChat
        case .linkOpened:
            return L.aiRoutine.editorControllerWhenYouOpenALink + place
        case .callEnded:
            return L.aiRoutine.editorControllerWhenACallEnds
        case .voiceReceived:
            return L.aiRoutine.editorControllerWhenAVoiceMessageArrives + privatePlace
        case .giftReceived:
            return L.aiRoutine.editorControllerWhenYouReceiveAGift
        case .memberJoined:
            return chats.map { L.aiRoutine.editorControllerWhenSomeoneJoins($0) } ?? L.aiRoutine.editorControllerWhenSomeoneJoinsAGroup
        case .downloadFinished:
            return L.aiRoutine.editorControllerWhenADownloadFinishes
        case .reactionReceived:
            return L.aiRoutine.editorControllerWhenSomeoneReactsToYourMessage + place
        case .storyPosted:
            return L.aiRoutine.editorControllerWhenYouPostAStory
        }
    }

    static func schedule(_ automation: LocalAgentAutomation) -> String {
        switch automation.kind {
        case .watch:
            return L.aiRoutine.editorControllerWhenAMessageArrivesIn(automation.title)
        case .schedule:
            let minutes = automation.everyMinutes
            if minutes <= 0 {
                return automation.nextRun.map { L.aiRoutine.editorControllerOnceAt(dateTime($0)) } ?? L.aiRoutine.editorControllerOnce
            }
            if minutes % 1440 == 0, let next = automation.nextRun {
                return L.aiRoutine.editorControllerRepeatAround(every(minutes), time(next))
            }
            return every(minutes)
        }
    }

    static func schedule(_ routine: LocalAgentRoutine, titles: [Int64: String]) -> String {
        switch routine {
        case let .automation(automation):
            return schedule(automation)
        case let .hook(hook):
            return event(hook, titles: titles)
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
            return hook.title.isEmpty ? event(hook, titles: [:]) : hook.title
        }
    }

    static func symbol(_ routine: LocalAgentRoutine) -> String {
        switch routine {
        case let .automation(automation):
            return automation.kind == .watch ? "bell" : "clock"
        case .hook:
            return "bolt"
        }
    }

    static func icon(_ routine: LocalAgentRoutine) -> CGImage? {
        return AIAssistantChats.symbol(symbol(routine), color: theme.colors.accent, size: 15)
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

    func withPaused(_ paused: Bool) -> LocalAgentRoutine {
        switch self {
        case let .automation(a):
            return .automation(LocalAgentAutomation(id: a.id, kind: a.kind, title: a.title, instructions: a.instructions, everyMinutes: a.everyMinutes, paused: paused, nextRun: a.nextRun, lastResult: a.lastResult, chatKey: a.chatKey, agent: a.agent))
        case let .hook(h):
            return .hook(LocalAgentHook(id: h.id, event: h.event, title: h.title, instructions: h.instructions, chats: h.chats, paused: paused, runs: h.runs, agent: h.agent, lastRun: h.lastRun))
        }
    }

    func pause(_ paused: Bool, client: LocalAgentClient) -> Result<Void, LocalAgentError> {
        switch self {
        case let .automation(automation):
            return client.pauseAutomation(id: automation.id, paused: paused)
        case let .hook(hook):
            return client.pauseHook(id: hook.id, paused: paused)
        }
    }

    func remove(client: LocalAgentClient) -> Result<Void, LocalAgentError> {
        switch self {
        case let .automation(automation):
            return client.removeAutomation(id: automation.id)
        case let .hook(hook):
            return client.removeHook(id: hook.id)
        }
    }
}

func AIRoutineChatTitles(context: any AccountContextProtocol, ids: Set<Int64>) -> Signal<[Int64: String], NoError> {
    return context.account.postbox.transaction { transaction -> [Int64: String] in
        var titles: [Int64: String] = [:]
        for id in ids {
            if let peer = transaction.getPeer(PeerId(id)) {
                titles[id] = peer.displayTitle
            }
        }
        return titles
    }
}
