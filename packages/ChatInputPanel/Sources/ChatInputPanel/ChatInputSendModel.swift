import InputDataUI
import ChatCore
import Cocoa
import LoomAppKit
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import InAppSettings
import AppTooltips
import ChatModeTypes

public enum ChatInputSendModel {
    static let fieldSize = NSMakeSize(40, 32)
    static let buttonSize = NSMakeSize(40, 40)
    static let fieldInset: CGFloat = 4, fieldTextGap: CGFloat = 6
    public static let fieldMotionDuration: Double = 0.22
    static let planeFlightOffset = NSMakePoint(-22, 18)

    static func animatesDictation(_ context: any AccountContextProtocol) -> Bool { !context.isLite(.animations) && !Platform.current.accessibility.reduceMotion }

    static func sendIcon(theme: TelegramPresentationTheme, editing: Bool) -> CGImage {
        editing ? theme.icons[.chat_header_done] : theme.icons[.send_message_large]
    }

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
            showSlowModeTimeoutTooltip(slowMode, for: anchor.view, rect: anchor.rect)
        }
    }

    static func activateSend(_ chatInteraction: ChatInteraction, dictating: Bool) {
        if dictating { chatInteraction.voiceTranscription?.perform(.edit) }
        else { chatInteraction.sendMessage(false, nil, chatInteraction.presentation.messageEffect) }
    }

    static func showSendMenu(_ chatInteraction: ChatInteraction, dictating: Bool, recordedAudio: Bool = false, event: NSEvent, anchor: NSView) {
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

    static func presentSendMenu(_ menu: ChatSendMenuFacts, chatInteraction: ChatInteraction, event: NSEvent, anchor: NSView) {
        var options = LoomMenuHost.Options(bottomAnchor: true)
        options.topWindow = menu.topWindow
        LoomMenuHost.show("chat.input.send.menu", bundle: ChatInputPanelBundle.bundle, data: menu.facts, event: event, for: anchor, account: chatInteraction.interactionContext, options: options) { [actions = menu.actions] id in
            if !ChatDictationShortcut.pick(id) { actions[id]?() }
        }
    }

    static func toggleRecordMode(_ chatInteraction: ChatInteraction) -> Bool {
        guard !chatInteraction.assistantLayout else { return false }
        FastSettings.toggleRecordingState()
        return true
    }

    static func showRecordModeTooltip(anchor: InteractionContentAnchor.Region) {
        getAppTooltip(for: FastSettings.recordingState == .voice ? .voiceRecording : .videoRecording, callback: { value in
            LoomTooltip.show(at: .init(view: anchor.view, rect: anchor.rect), text: value)
        })
    }

    static func menuEvent(_ event: NSEvent?, anchor: InteractionContentAnchor.Region, atPointer: Bool) -> NSEvent? {
        guard let window = anchor.view.window else { return nil }
        if let event, event.window === window { return event }
        let center = NSPoint(x: anchor.rect.midX, y: anchor.rect.midY)
        let location = atPointer ? window.mouseLocationOutsideOfEventStream : anchor.view.convert(center, to: nil)
        return NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }
}
