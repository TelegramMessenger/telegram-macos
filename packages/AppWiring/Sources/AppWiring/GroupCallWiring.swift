import CallsUI
import ChatListUI
import GroupCallScreenUI
import InAppSettings
import InputTextView
import InputView
import TelegramCallsCore

extension LoomRichInputControl: @retroactive GroupCallRichInput {
    public func insertRichText(_ text: Updated_ChatTextInputState) { insert(text) }
}

extension DesktopCapturerWindow: @retroactive GroupCallDesktopCapturerPicker {
    public func orderFrontPicker() { orderFront(nil) }
    public func orderOutPicker() { orderOut(nil) }
}

public func groupCallHooks() -> GroupCallScreenUIHooks {
    var hooks = GroupCallScreenUIHooks()
    hooks.forceUpdateStatusBarIconByDockTile = forceUpdateStatusBarIconByDockTile
    hooks.getCrossAccountGroupCall = { ($0 as? AppShared)?.getCrossAccountGroupCall() }
    hooks.updateCurrentGroupCallValue = { ($0 as? AppShared)?.updateCurrentGroupCallValue($1) }
    hooks.showGroupCall = { ($0 as? AppShared)?.showGroupCall(with: $1) }
    hooks.groupCallContext = { ($0 as? AppShared)?.groupCallContext ?? .single(nil) }
    hooks.currentCall = { ($0 as? AppShared).flatMap { $0.getCrossAccountGroupCall()?.call.internalId ?? $0.getCrossAccountCallSession()?.internalId } }
    hooks.callRoom = { ($0 as? any AppAccountContext)?.loomAppData.callRoom }
    hooks.settingsSession = { context, input in
        guard let context = context as? any AppAccountContext else { return nil }
        let call = input.call
        let manager = call.sharedContext.accountManager
        return context.loomAppData.activeCall(peerId: call.peerId, creator: call.peer?.groupAccess.isCreator == true, settings: input.settings, captions: input.captionState, edit: { [weak input] edit in
            guard let input else { return }
            switch edit {
            case let .title(title, force): call.updateTitle(title, force: force)
            case let .identity(id): call.reconnect(as: id)
            case let .comments(enabled): call.updateMessagesEnabled(isEnabled: enabled)
            case let .record(on, title, orientation): call.setShouldBeRecording(on, title: on ? title : nil, videoOrientation: on ? orientation : nil)
            case let .mute(muted): call.updateDefaultParticipantsAreMuted(isMuted: muted)
            case let .input(value):
                let mode: VoiceChatInputMode = value == "always" ? .always : value == "pushToTalk" ? .pushToTalk : .none
                _ = updateVoiceCallSettingsSettingsInteractively(accountManager: manager) { $0.withUpdatedMode(mode) }.start()
            case let .noise(enabled):
                _ = updateVoiceCallSettingsSettingsInteractively(accountManager: manager) { $0.withUpdatedNoiseSuppression(enabled) }.start()
            case let .captions(enabled): input.captions?.setEnabled(enabled, remember: true)
            case .resetLink: call.resetListenerLink()
            }
        }, end: { call.sharedContext.endGroupCall(terminate: true) })
    }
    hooks.makeNewVoiceChatConfirmation = { context, newPeerId in
        makeNewCallConfirmation(accountContext: context, newPeerId: newPeerId, newCallType: .voiceChat)
    }
    hooks.selectGroupCallJoiner = { context, peerId, completion, canBeScheduled in
        selectGroupCallJoiner(context: context, peerId: peerId, completion: completion, canBeScheduled: canBeScheduled, waiting: ambientInlineWait(context.window, bound: true))
    }
    hooks.isCallActionBlockedByPasscodeLock = callActionBlockedByPasscodeLock
    hooks.presentDesktopCapturerWindow = presentDesktopCapturerWindow
    hooks.findRichInput = LoomRichInputControl.find
    return hooks
}
