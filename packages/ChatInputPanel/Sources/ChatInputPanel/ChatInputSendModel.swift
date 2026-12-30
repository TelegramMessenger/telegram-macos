import InputDataUI; import Foundation
import ChatCore
import LoomCore; import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InAppSettings
import ChatModeTypes

enum ChatRecordingTooltip: String {
    case voiceRecording = "app_tooltip_voice_recording_1"
    case videoRecording = "app_tooltip_video_recording_1"
    case pauseRecording = "app_tooltip_pause_recording_1"

    func nextText() -> String? {
        let defaults = UserDefaults.settings
        let shownCount = defaults.integer(forKey: rawValue)
        if self == .pauseRecording, shownCount >= 4 { return nil }
        defaults.set(shownCount + 1, forKey: rawValue)
        switch self {
        case .voiceRecording: return L.app.tooltipVoiceRecord
        case .videoRecording: return L.app.tooltipVideoRecord
        case .pauseRecording: return L.app.tooltipPauseRecording
        }
    }
}

public enum ChatInputSendModel {
    static func animatesDictation(_ context: any AccountContextProtocol) -> Bool { !context.isLite(.animations) && !Platform.current.accessibility.reduceMotion }

    static func cancelInline(_ chatInteraction: ChatInteraction) {
        if case let .contextRequest(_, query) = chatInteraction.presentation.inputContext {
            if query.isEmpty { chatInteraction.clearInput() } else { chatInteraction.clearContextQuery() }
        }
    }

    static func stop(_ chatInteraction: ChatInteraction) {
        if let contents = chatInteraction.mode.customChatContents { return contents.stopAnswering() }
        _ = chatInteraction.interactionContext.engine.messages.stopIncomingTypingDraft(
            peerId: chatInteraction.peerId, threadId: chatInteraction.chatLocation.threadId
        ).startStandalone()
    }

    static func slowModeTap(_ chatInteraction: ChatInteraction, anchor: InteractionContentAnchor.Region) {
        if let totalBoostNeed = chatInteraction.presentation.totalBoostNeed {
            chatInteraction.boostToUnrestrict(.unblockSlowmode(totalBoostNeed))
        } else if let slowMode = chatInteraction.presentation.slowMode {
            showSlowModeTimeoutTooltip(slowMode, at: anchor)
        }
    }

    static func activateSend(_ chatInteraction: ChatInteraction, dictating: Bool) {
        if dictating { chatInteraction.voiceTranscription?.perform(.edit) }
        else { chatInteraction.sendMessage(false, nil, chatInteraction.presentation.messageEffect) }
    }

    static func schedule(_ chatInteraction: ChatInteraction) -> Bool {
        let menu = sendMessageMenuFacts(chatInteraction: chatInteraction, send: { [weak chatInteraction] silent, schedule in
            chatInteraction?.sendMessage(silent, schedule, chatInteraction?.presentation.messageEffect)
        })
        guard let menu, let schedule = menu.actions["schedule"],
              LoomMenuHost.evaluate("chat.input.send.menu", bundle: ChatInputPanelBundle.bundle, handler: "schedules", arguments: [.record(LoomRecord(menu.facts))]) == .bool(true) else { return false }
        schedule()
        return true
    }

    static func showSendMenu(_ chatInteraction: ChatInteraction, dictating: Bool, recordedAudio: Bool = false, event: PlatformInputEvent, anchor: PlatformHost) {
        if dictating {
            guard let transcription = chatInteraction.voiceTranscription else { return }
            LoomMenuHost.show("chat.input.dictation.menu", bundle: ChatInputPanelBundle.bundle, data: transcription.languageMenuData(recordedAudio: recordedAudio), event: event, for: anchor, account: chatInteraction.interactionContext) { [weak transcription] id in
                ChatVoiceTranscription.pickMenu(id, in: transcription)
            }
            return
        }
        let sendMenu = chatInteraction.sendMessageMenu(false) |> deliverOnMainQueue
        _ = sendMenu.startStandalone(next: { [weak chatInteraction] menu in
            if let menu, let chatInteraction { presentSendMenu(menu, chatInteraction: chatInteraction, event: event, anchor: anchor) }
        })
    }

    static func presentSendMenu(_ menu: ChatSendMenuFacts, chatInteraction: ChatInteraction, event: PlatformInputEvent, anchor: PlatformHost) {
        var options = LoomMenuHost.Options(bottomAnchor: true)
        options.topWindow = menu.topWindow
        LoomMenuHost.show("chat.input.send.menu", bundle: ChatInputPanelBundle.bundle, data: menu.facts, event: event, for: anchor, account: chatInteraction.interactionContext, options: options) { [actions = menu.actions] id in
            if !ChatDictationShortcut.pick(id) { actions[id]?() }
        }
    }

    static func toggleRecordMode(_ chatInteraction: ChatInteraction) -> Bool {
        guard !chatInteraction.assistantLayout else { return false }
        DeviceSettings.toggleRecordingState()
        return true
    }

    static func showRecordModeTooltip(anchor: InteractionContentAnchor.Region) {
        let tooltip: ChatRecordingTooltip = DeviceSettings.recordingState == .voice ? .voiceRecording : .videoRecording
        if let value = tooltip.nextText() {
            LoomTooltip.show(at: .init(view: anchor.view, rect: anchor.rect), text: value)
        }
    }

    static func menuEvent(_ event: PlatformInputEvent?, anchor: InteractionContentAnchor.Region, atPointer: Bool) -> PlatformInputEvent? {
        guard let window = anchor.view.hostWindow else { return nil }
        if let event, event.hostWindow === window { return event }
        let center = NSPoint(x: anchor.rect.midX, y: anchor.rect.midY)
        let location = atPointer ? window.pointerLocation : anchor.view.convert(center, to: nil)
        return Platform.current.input.pointerEvent(.rightMouseDown, at: location, in: window)
    }
}
