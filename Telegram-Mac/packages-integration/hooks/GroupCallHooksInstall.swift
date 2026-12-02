import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import CallsUI
import DateSelectorUI
import LoomCore
import TelegramCallsCore
import GroupCallScreenUI

func installGroupCallUIHooks() {
    GroupCallUIHooks.install(GroupCallUIHooks(applyGroupCallResult: { sharedContext, callContext in
        guard let callContext = callContext as? GroupCallContext else {
            return
        }
        applyGroupCallResult(sharedContext.concrete, callContext)
    }, implementDateSelectorFunctions: { libraries, context, futureDays, formatsTime in
        DateSelectorLoomFunctions.implement(libraries, context: context, futureDays: futureDays, formatsTime: formatsTime)
    }))
}
