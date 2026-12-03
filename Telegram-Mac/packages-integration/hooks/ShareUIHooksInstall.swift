import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ShareUI

extension SelectCallbackObject: @retroactive ShareSelectCallbackObject {

}

func installShareUIHooks() {
    ShareUIHooks.install(ShareUIHooks(chatListFilterId: { filter in
        return filter.id
    }))
}
