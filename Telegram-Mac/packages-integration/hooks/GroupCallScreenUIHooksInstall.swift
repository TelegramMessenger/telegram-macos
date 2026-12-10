import ChatListUI
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import CallsUI
import GroupCallScreenUI
import ChatUI
import ChatModeTypes
import TelegramCallsCore
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import TelegramTheme
import EntertainmentUI
import AudioPlayerUI
import DiceCache
import PremiumStatusViews
import Reactions
import SceneEffects
import SystemPermissions
import InputTextView

extension LoomRichInputControl: @retroactive GroupCallRichInput {
    public func insertRichText(_ text: NSAttributedString) {
        insert(text)
    }
}

extension DesktopCapturerWindow: @retroactive GroupCallDesktopCapturerPicker {
    public var windowLevel: NSWindow.Level {
        get { level }
        set { level = newValue }
    }

    public func orderFrontPicker() {
        orderFront(nil)
    }

    public func orderOutPicker() {
        orderOut(nil)
    }
}

extension GroupCallContext {
    var navigationLoomBinding: CallNavigationLoomView.Binding {
        let state = navigationHeaderState |> map { model in
            CallNavigationLoomView.State(
                title: model.title,
                status: model.status,
                isMuted: model.isMuted,
                isSpeaking: model.isSpeaking,
                isConnected: model.isConnected,
                canUnmute: model.canUnmute
            )
        }
        return CallNavigationLoomView.Binding(
            state: state,
            audioLevel: navigationHeaderAudioLevel,
            canBeRemoved: call.canBeRemoved,
            isFlat: call.sharedContext.isLite(.blur),
            endLabel: { GroupCallContext.navigationEndCallLabel() },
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
    }, generateFakeIconReversed: { foregroundColor, backgroundColor in
        return generateFakeIconReversed(foregroundColor: foregroundColor, backgroundColor: backgroundColor)
    }, generateScamIconReversed: { foregroundColor, backgroundColor in
        return generateScamIconReversed(foregroundColor: foregroundColor, backgroundColor: backgroundColor)
    }, reactionsListWidth: { count, maxCount, allowToAll in
        return ContextAddReactionsListView.width(for: count, maxCount: maxCount, allowToAll: allowToAll)
    }, groupCallContext: { sharedContext in
        return sharedContext.concrete.groupCallContext
    }, makeMessageEmojiPicker: { context, onSendEmoji, onSendAnimatedEmoji in
        let panel = EmojiesPanel()
        guard let controller = EmojiesController(context, panel: panel, presentation: TelegramThemeHooks.shared.darkAppearance()) else { return nil }
        let interactions = EntertainmentInteractions(.emoji, peerId: context.peerId)
        interactions.sendEmoji = { emoji, _ in
            onSendEmoji(emoji)
        }
        interactions.sendAnimatedEmoji = { sticker, _, _, _, _ in
            onSendAnimatedEmoji(sticker.file._parse())
        }
        guard let chatInteraction = AppActions.perform(.entertainmentMakeChatInteraction, context, context.peerId) else { return nil }
        panel.update(with: interactions, chatInteraction: chatInteraction)
        return controller
    })
    hooks.emojiesReactions = { context, limit in
        context.diceCache.emojies_reactions(limit)
    }
    hooks.availableReactionsState = { context in
        context.reactions.stateValue
    }
    hooks.playCustomReactionEffect = { view, frame, context, fileId in
        let effect = CustomReactionEffectView(frame: frame, context: context, fileId: fileId)
        effect.isEventLess = true
        effect.triggerOnFinish = { [weak effect] in effect?.removeFromSuperview() }
        view.addSubview(effect)
    }
    hooks.hasPremiumStatusControl = { peer, left in
        PremiumStatusControl.hasControl(peer, left: left)
    }
    hooks.premiumStatusControlSize = { peer, isBig, left in
        PremiumStatusControl.controlSize(peer, isBig, left: left)
    }
    hooks.requestMicrophonePermission = {
        requestMicrophonePermission()
    }
    hooks.openMicrophoneSystemSettings = {
        openSystemSettings(.microphone)
    }
    hooks.makeCallLevelBarImage = { color in
        CallSettingsLoom.levelBar(color)
    }
    hooks.makeNewVoiceChatConfirmation = { context, newPeerId in
        makeNewCallConfirmation(accountContext: context, newPeerId: newPeerId, newCallType: .voiceChat)
    }
    hooks.makeDisplayAsCreateController = { context, peerId, list, completion, canBeScheduled, isCreator in
        GroupCallDisplayAsController(context: context, mode: .create, peerId: peerId, list: list, completion: completion, canBeScheduled: canBeScheduled, isCreator: isCreator)
    }
    hooks.selectGroupCallJoiner = { context, peerId, completion, canBeScheduled in
        selectGroupCallJoiner(context: context, peerId: peerId, completion: completion, canBeScheduled: canBeScheduled)
    }
    hooks.applyGroupCallResult = { sharedContext, callContext in
        applyGroupCallResult(sharedContext, callContext)
    }
    hooks.isCallActionBlockedByPasscodeLock = { window in
        callActionBlockedByPasscodeLock(window)
    }
    hooks.presentDesktopCapturerWindow = { mode, select, devices, microIsOff, context in
        presentDesktopCapturerWindow(mode: mode, select: select, devices: devices, microIsOff: microIsOff, context: context)
    }
    hooks.makeAvatarMenuItem = { peer, context in
        GroupCallAvatarMenuItem(peer, context: context)
    }
    hooks.findRichInput = { view, id in
        LoomRichInputControl.find(in: view, id: id)
    }
    GroupCallScreenUIHooks.install(hooks)
}
