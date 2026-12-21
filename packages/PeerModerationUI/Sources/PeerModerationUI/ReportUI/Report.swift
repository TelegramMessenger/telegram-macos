import InputDataUI
import LoomAppKit
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils



public func reportComplicated(context: (any AccountContextProtocol), subject: ReportContentSubject, title: String) {
    
    _ = withLoomSpinner(context.engine.messages.reportContent(subject: subject, option: nil, message: nil), progress: LoomSpinnerBinding.current, window: context.window, delay: LoomSpinnerBinding.control).start(next: { result in
        switch result {
        case .reported:
            LoomAppUI.toast(L.chatMessage.sponsoredReportSuccess, for: context.window)
        case let .options(titleInfo, options):
            showComplicatedReport(context: context, title: titleInfo, info: nil, header: title, data: .init(subject: .list(options.map { .init(string: $0.text, id: $0.option) }), title: L.chatMessage.sponsoredReportOptionTitle), report: { report in
                return context.engine.messages.reportContent(subject: subject, option: report.id, message: report.string) |> `catch` { error in
                    return .single(.reported)
                } |> deliverOnMainQueue |> map { result in
                    switch result {
                    case let .options(_, options):
                        return .init(subject: .list(options.map { .init(string: $0.text, id: $0.option) }), title: report.string)
                    case .reported:
                        LoomAppUI.toast(L.chatMessage.sponsoredReportSuccess, for: context.window)
                        return nil
                    case let .addComment(optional, option):
                        return .init(subject: .comment(optional: optional, id: option), title: report.string)
                    }
                }
            })
        case .addComment:
            break
        }
    }, error: { _ in
        LoomAppUI.info(L.unscoped.unknownError, for: context.window)
    })
    
}
