import ChatListUI
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import GroupCallScreenUI
import ChatUI
import ChatModeTypes
import TelegramUtils
import TelegramMediaUtils
import TelegramTheme
import EntertainmentUI
import AudioPlayerUI

func installGroupCallScreenUIHooks() {
    GroupCallScreenUIHooks.install(GroupCallScreenUIHooks(forceUpdateStatusBarIconByDockTile: { sharedContext in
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
    }))
}
