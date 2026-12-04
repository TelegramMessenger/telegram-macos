import ChatListUI
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import GroupCallScreenUI
import ChatUI
import ChatModeTypes
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import TelegramTheme
import EntertainmentUI
import AudioPlayerUI
import DiceCache
import PremiumStatusUI
import Reactions
import SceneEffects
import SystemPermissions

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
    GroupCallScreenUIHooks.install(hooks)
}
