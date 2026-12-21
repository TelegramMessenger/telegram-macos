import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI

public func reportReasonSelector(context: (any AccountContextProtocol)) -> Signal<ReportReasonValue, NoError> {
    let promise: ValuePromise<ReportReasonValue> = ValuePromise()
    let reasons: [String: ReportReason] = [
        "spam": .spam, "fake": .fake, "violence": .violence, "porno": .porno,
        "childAbuse": .childAbuse, "copyright": .copyright, "personalDetails": .personalDetails,
        "illegalDrugs": .illegalDrugs, "custom": .custom,
    ]
    LoomScreens.open("report.reason", context: context, presentation: .modal, onResult: { value in
        guard let pair = value.asList, pair.count == 2, let reason = reasons[pair[0].text], let comment = pair[1].asString else { return }
        promise.set(.init(reason: reason, comment: comment))
    })
    return promise.get() |> take(1)
}
