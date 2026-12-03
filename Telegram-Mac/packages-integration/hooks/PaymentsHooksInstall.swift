import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import PaymentsUI

func installPaymentsUIHooks() {
    installPaymentsHooks(.init(meUrlHost: {
        return appDelegate?.currentContext?.meUrlHost
    }))
}
