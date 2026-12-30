import InputDataUI
import Foundation
import LoomUI
import PlatformServices
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramUtils



public func reportComplicated(context: (any AccountContextProtocol), subject: ReportContentSubject, title: String) {
    func page(_ choice: ComplicatedReport.Report?) -> Signal<ComplicatedReport?, NoError> {
        return complicatedReportPage(context.engine.messages.reportContent(subject: subject, option: choice?.id, message: choice?.string), title: choice?.string) { sent in
            if sent {
                LoomAppUI.toast(L.chatMessage.sponsoredReportSuccess, for: context.hostWindow)
            } else {
                LoomAppUI.info(L.unscoped.unknownError, for: context.hostWindow)
            }
        }
    }
    _ = withLoomSpinner(page(nil), progress: LoomSpinnerBinding.current, window: context.hostWindow, delay: LoomSpinnerBinding.control).start(next: { first in
        guard let first else { return }
        showComplicatedReport(context: context, title: first.title, info: nil, header: title, data: first, report: page)
    })
}

func complicatedReportPage(_ request: Signal<ReportContentResult, ReportContentError>, title: String?, finished: @escaping (_ sent: Bool) -> Void) -> Signal<ComplicatedReport?, NoError> {
    return request |> deliverOnMainQueue |> map { result -> ComplicatedReport? in
        switch result {
        case let .options(heading, options):
            return .init(subject: .list(options.map { .init(string: $0.text, id: $0.option) }), title: title ?? heading)
        case .reported:
            finished(true)
            return nil
        case let .addComment(optional, option):
            return .init(subject: .comment(optional: optional, id: option), title: title ?? "")
        }
    } |> `catch` { _ -> Signal<ComplicatedReport?, NoError> in
        finished(false)
        return .complete()
    }
}

func reportPhoto(context: any AccountContextProtocol, peerId: EnginePeer.Id, window: @escaping () -> PlatformWindow?) {
    let report = photoReport { context.engine.peers.reportPeerPhoto(peerId: peerId, reason: $0, message: $1) |> deliverOnMainQueue |> afterCompleted {
        LoomAppUI.toast(L.chatMessage.sponsoredReportSuccess, for: window() ?? context.hostWindow)
    } }
    showComplicatedReport(context: context, title: L.report.complicatedPhotoReason, info: nil, header: L.report.complicatedPhotoTitle, data: report.first, report: report.next, window: window())
}

func photoReport(_ request: @escaping (ReportReason, String) -> Signal<Void, NoError>) -> (first: ComplicatedReport, next: (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>) {
    let reasons: [(ReportReason, String)] = [
        (.spam, L.reportReason.spam), (.fake, L.reportReason.fake), (.violence, L.reportReason.violence), (.childAbuse, L.reportReason.childAbuse), (.porno, L.reportReason.porno),
        (.copyright, L.reportReason.copyright), (.illegalDrugs, L.reportReason.drugs), (.personalDetails, L.reportReason.personalDetails), (.custom, L.reportReason.other),
    ]
    return (.init(subject: .list(reasons.enumerated().map { .init(string: $1.1, id: Data([UInt8($0)])) }), title: L.report.complicatedPhotoReason), { choice in
        guard choice.id.count > 1 else { return .single(.init(subject: .comment(optional: true, id: choice.id + [1]), title: choice.string)) }
        return request(reasons[Int(choice.id[0])].0, choice.string) |> map { _ in nil } |> then(.single(nil))
    })
}

enum AdReportEnd {
    case sent, alreadySent, premiumRequired, refused
}

public func reportAd(context: any AccountContextProtocol, window: @escaping () -> PlatformWindow?, opaqueId: Data, accepted: @escaping () -> Void) -> Signal<Never, NoError> {
    return adReport(title: L.chatMessage.sponsoredReportOptionTitle, request: { context.engine.messages.reportAdMessage(opaqueId: opaqueId, option: $0) }, show: { heading, page, report in
        guard let window = window() else { return }
        showComplicatedReport(context: context, title: heading, info: L.chatMessage.sponsoredReportLearnMore, header: L.chatMessage.sponsoredReport, data: page, report: report, window: window)
    }, finished: { end in
        if end == .sent { accepted() }
        guard let window = window() else { return }
        switch end {
        case .sent:
            LoomAppUI.toast(L.chatMessage.sponsoredReportSuccess, for: window)
        case .alreadySent:
            LoomAppUI.toast(L.chatMessage.sponsoredReportAready, for: window)
        case .premiumRequired:
            context.showPremium(.no_ads, features: true, in: window)
        case .refused:
            LoomAppUI.info(L.unscoped.unknownError, for: window)
        }
    })
}

func adReport(title: String, request: @escaping (Data?) -> Signal<ReportAdMessageResult, ReportAdMessageError>, show: @escaping (String, ComplicatedReport, @escaping (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>) -> Void, finished: @escaping (AdReportEnd) -> Void) -> Signal<Never, NoError> {
    func answer(to choice: ComplicatedReport.Report?) -> Signal<(heading: String, page: ComplicatedReport)?, NoError> {
        return request(choice?.id) |> deliverOnMainQueue |> map { result in
            switch result {
            case let .options(heading, options):
                return (heading, .init(subject: .list(options.map { .init(string: $0.text, id: $0.option) }), title: choice?.string ?? title))
            case .reported:
                finished(choice == nil ? .alreadySent : .sent)
            case .adsHidden:
                break
            }
            return nil
        } |> `catch` { error in
            finished(error == .premiumRequired ? .premiumRequired : .refused)
            return error == .premiumRequired ? .single(nil) : .complete()
        }
    }
    return answer(to: nil) |> mapToSignal { first in
        if let first { show(first.heading, first.page) { answer(to: $0) |> map { $0?.page } } }
        return .complete()
    }
}
