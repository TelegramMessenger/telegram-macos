import Cocoa
import TGUIKit
import TelegramMediaUtils
import CallsUI
import TelegramTheme
import InputDataUI

func installCallSettingsUIHooks() {
    CallSettingsHooks.install(CallSettingsHooks(devicesContext: { sharedContext in
        return (sharedContext as! SharedAccountContext).devicesContext
    }, loomEnvironment: { presentation in
        return telegramLoomEnvironment(presentation)
    }, chatMessagePhoto: { account, imageReference, peer, scale in
        return chatMessagePhoto(account: account, imageReference: imageReference, peer: peer, scale: scale)
    }))
}
