import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI

public func reportReasonSelector(context: (any AccountContextProtocol)) -> Signal<ReportReasonValue, NoError> {
    let promise: ValuePromise<ReportReasonValue> = ValuePromise()
    let callback: (ReportReasonValue) -> Void = { reason in
        promise.set(reason)
    }
    LoomScreens.open("report.reason", context: context, native: ["callback": callback], presentation: .modal)
    return promise.get() |> take(1)
}
