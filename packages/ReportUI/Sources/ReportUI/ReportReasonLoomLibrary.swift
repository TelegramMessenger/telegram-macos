import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import LoomTelegram

enum ReportReasonLoomLibrary {
    static func make(context: any AccountContextProtocol, callback: @escaping (ReportReasonValue) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementAction("report.select") { args, call in
            guard let reason = args.first.flatMap({ reportReason($0.text) }),
                  let origin = call.origin as? NSView,
                  let selectedComment = LoomScreenController.owner(of: origin)?.loomView?.runtime.value(of: "selectedComment") else { return }
            if let comment = selectedComment.asString {
                callback(.init(reason: reason, comment: comment))
                return
            }
            let window = (origin.window as? Window) ?? context.window
            if let details = LoomScreens.controller("report.details", context: context, onResult: { result in
                if let comment = result.asString {
                    callback(.init(reason: reason, comment: comment))
                }
            }) as? ModalViewController {
                showModal(with: details, for: window)
            }
        }
        return libraries
    }

    private static func reportReason(_ name: String) -> ReportReason? {
        switch name {
        case "spam":
            return .spam
        case "fake":
            return .fake
        case "violence":
            return .violence
        case "porno":
            return .porno
        case "childAbuse":
            return .childAbuse
        case "copyright":
            return .copyright
        case "personalDetails":
            return .personalDetails
        case "illegalDrugs":
            return .illegalDrugs
        case "custom":
            return .custom
        default:
            return nil
        }
    }
}
