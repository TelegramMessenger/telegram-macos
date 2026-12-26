import CallsUI
import ChatListUI
import GroupCallScreenUI
import InputTextView
import InputView

extension LoomRichInputControl: @retroactive GroupCallRichInput {
    public func insertRichText(_ text: Updated_ChatTextInputState) { insert(text) }
}

extension DesktopCapturerWindow: @retroactive GroupCallDesktopCapturerPicker {
    public func orderFrontPicker() { orderFront(nil) }
    public func orderOutPicker() { orderOut(nil) }
}

func connectGroupCalls() {
    GroupCallScreenUIHooks.forceUpdateStatusBarIconByDockTile = forceUpdateStatusBarIconByDockTile
    GroupCallScreenUIHooks.getCrossAccountGroupCall = { ($0 as? AppShared)?.getCrossAccountGroupCall() }
    GroupCallScreenUIHooks.updateCurrentGroupCallValue = { ($0 as? AppShared)?.updateCurrentGroupCallValue($1) }
    GroupCallScreenUIHooks.showGroupCall = { ($0 as? AppShared)?.showGroupCall(with: $1) }
    GroupCallScreenUIHooks.groupCallContext = { ($0 as? AppShared)?.groupCallContext ?? .single(nil) }
    GroupCallScreenUIHooks.currentCall = { ($0 as? AppShared).flatMap { $0.getCrossAccountGroupCall()?.call.internalId ?? $0.getCrossAccountCallSession()?.internalId } }
    GroupCallScreenUIHooks.makeNewVoiceChatConfirmation = { context, newPeerId in
        makeNewCallConfirmation(accountContext: context, newPeerId: newPeerId, newCallType: .voiceChat)
    }
    GroupCallScreenUIHooks.selectGroupCallJoiner = { context, peerId, completion, canBeScheduled in
        selectGroupCallJoiner(context: context, peerId: peerId, completion: completion, canBeScheduled: canBeScheduled, waiting: ambientInlineWait(context.window, bound: true))
    }
    GroupCallScreenUIHooks.isCallActionBlockedByPasscodeLock = callActionBlockedByPasscodeLock
    GroupCallScreenUIHooks.presentDesktopCapturerWindow = presentDesktopCapturerWindow
    GroupCallScreenUIHooks.findRichInput = LoomRichInputControl.find
}
