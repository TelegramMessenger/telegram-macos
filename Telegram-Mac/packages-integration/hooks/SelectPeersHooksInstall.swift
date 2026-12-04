import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import SelectPeersUI
import ChannelAdminUI

func installSelectPeersUIHooks() {
    SelectPeersHooks.install(SelectPeersHooks(stringForRight: { right, isGroup, defaultBannedRights in
        return stringForRight(right: right, isGroup: isGroup, defaultBannedRights: defaultBannedRights)
    }))
}
