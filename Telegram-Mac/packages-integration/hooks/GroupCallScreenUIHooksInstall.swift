import ChatListUI
import Cocoa
import CallsUI
import GroupCallScreenUI
import InAppSettings
import OnDeviceSpeech
import TelegramMedia
import TelegramTheme
import FeatureScreensUI
import SceneEffects

import InputTextView
import InputView
import LoomUI

extension LoomRichInputControl: @retroactive GroupCallRichInput {
    public func insertRichText(_ text: Updated_ChatTextInputState) { insert(text) }
}

extension DesktopCapturerWindow: @retroactive GroupCallDesktopCapturerPicker {
    public var windowLevel: NSWindow.Level {
        get { level }
        set { level = newValue }
    }

    public func orderFrontPicker() { orderFront(nil) }

    public func orderOutPicker() { orderOut(nil) }
}

extension GroupCallContext {
    var navigationLoomBinding: CallNavigationLoomContent.Binding {
        CallNavigationLoomContent.Binding(
            facts: navigationHeaderFacts,
            audioLevel: navigationHeaderAudioLevel,
            canBeRemoved: call.canBeRemoved,
            isFlat: call.sharedContext.isLite(.blur),
            open: { [weak self] in self?.present() },
            mute: { [weak self] in self?.call.toggleIsMuted() },
            leave: { [weak self] in self?.leave() }
        )
    }
}

func installGroupCallScreenUIHooks() {
    var hooks = GroupCallScreenUIHooks(forceUpdateStatusBarIconByDockTile: { sharedContext in
        forceUpdateStatusBarIconByDockTile(sharedContext: sharedContext.concrete)
    }, getCrossAccountGroupCall: { sharedContext in
        return sharedContext.concrete.getCrossAccountGroupCall()
    }, updateCurrentGroupCallValue: { sharedContext, value in
        sharedContext.concrete.updateCurrentGroupCallValue(value)
        observeAIAssistantGroupCall(value)
    }, showGroupCall: { sharedContext, context in
        sharedContext.concrete.showGroupCall(with: context)
    }, makeVolumeMenuItem: { volume, didUpdateValue in
        return SliderContextMenuItem(volume: volume, didUpdateValue)
    }, groupCallContext: { sharedContext in
        return sharedContext.concrete.groupCallContext
    }, makeMessageEmojiPicker: { context, onSendEmoji, onSendAnimatedEmoji in
        AppEmojiPicker(context, presentation: TelegramThemeHooks.shared.darkAppearance(), sendEmoji: { emoji, _ in
            onSendEmoji(emoji)
        }, sendAnimatedEmoji: { sticker, _, _, _, _ in
            onSendAnimatedEmoji(sticker.file._parse())
        })?.controller
    })
    hooks.callRoom = { context, session in
        guard let context = context as? AccountContext else { return nil }
        return context.loomAppData.callRoom(peer: session.data.call.peerId, state: { [weak session] count, update in
            session?.subscribe(messages: count, update: update) ?? {}
        }, levels: { [weak session] update in session?.subscribeLevels(update) ?? {} },
        connection: { [weak session] update in session?.subscribeConnection(update) ?? {} },
        perform: { [weak session] name, args in session?.perform(name, args) }, ban: { [weak session] peer, member in
            session?.ban(peer, member)
        })
    }
    hooks.settingsSession = { context, input in
        guard let context = context as? AccountContext else { return nil }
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
    hooks.emojiesReactions = { context, limit in context.diceCache.emojies_reactions(limit) }
    hooks.makeCustomReactionEffect = { context, fileId, size in
        CustomReactionEffect(frame: NSRect(origin: .zero, size: size), context: context, fileId: fileId).map(CustomReactionOverlay.init)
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
    GroupCallScreenUIHooks.install(hooks)
}

final class CustomReactionOverlay: LoomOverlayEffect {
    let layer = CALayer()
    private let effect: CustomReactionEffect

    init(_ effect: CustomReactionEffect) { self.effect = effect }

    deinit { effect.view.removeFromSuperview() }

    func play(finished: @escaping () -> Void) {
        guard let host = layer.superlayer?.superlayer?.delegate as AnyObject? as? LoomView else {
            finished()
            return
        }
        effect.triggerOnFinish = finished
        effect.view.frame = layer.frame
        host.addSubview(effect.view)
    }
}
