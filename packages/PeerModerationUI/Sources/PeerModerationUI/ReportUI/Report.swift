import InputDataUI
import Foundation
import LoomCore
import LoomUI
import PlatformServices
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils



public func reportComplicated(context: (any AccountContextProtocol), subject: ReportContentSubject, title: String) {
    
    _ = withLoomSpinner(context.engine.messages.reportContent(subject: subject, option: nil, message: nil), progress: LoomSpinnerBinding.current, window: context.hostWindow, delay: LoomSpinnerBinding.control).start(next: { result in
        switch result {
        case .reported:
            LoomAppUI.toast(L.chatMessage.sponsoredReportSuccess, for: context.hostWindow)
        case let .options(titleInfo, options):
            showComplicatedReport(context: context, title: titleInfo, info: nil, header: title, data: .init(subject: .list(options.map { .init(string: $0.text, id: $0.option) }), title: L.chatMessage.sponsoredReportOptionTitle), report: { report in
                return complicatedReportPage(context.engine.messages.reportContent(subject: subject, option: report.id, message: report.string), title: report.string) { sent in
                    if sent {
                        LoomAppUI.toast(L.chatMessage.sponsoredReportSuccess, for: context.hostWindow)
                    } else {
                        LoomAppUI.info(L.unscoped.unknownError, for: context.hostWindow)
                    }
                }
            })
        case .addComment:
            break
        }
    }, error: { _ in
        LoomAppUI.info(L.unscoped.unknownError, for: context.hostWindow)
    })
    
}

func complicatedReportPage(_ request: Signal<ReportContentResult, ReportContentError>, title: String, finished: @escaping (_ sent: Bool) -> Void) -> Signal<ComplicatedReport?, NoError> {
    return request |> deliverOnMainQueue |> map { result -> ComplicatedReport? in
        switch result {
        case let .options(_, options):
            return .init(subject: .list(options.map { .init(string: $0.text, id: $0.option) }), title: title)
        case .reported:
            finished(true)
            return nil
        case let .addComment(optional, option):
            return .init(subject: .comment(optional: optional, id: option), title: title)
        }
    } |> `catch` { _ -> Signal<ComplicatedReport?, NoError> in
        finished(false)
        return .single(nil)
    }
}
