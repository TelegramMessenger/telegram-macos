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

func reportPhoto(context: any AccountContextProtocol, peerId: EnginePeer.Id, photoId: Int64, window: @escaping () -> PlatformWindow?) {
    let current = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> map { $0?._asPeer().largeProfileImage?.profilePhotoId }
    let report = photoReport(photoId, current: current, send: { context.engine.peers.reportPeerPhoto(peerId: peerId, reason: $0, message: $1) }) {
        LoomAppUI.info(L.report.complicatedPhotoChanged, for: window() ?? context.hostWindow)
    }
    _ = LoomScreens.present("report.complicated", context: context, state: ["page": .record(["kind": .string("photo")])], native: ["report": report], window: window())
}

func photoReport(_ photoId: Int64, current: Signal<Int64?, NoError>, send: @escaping (ReportReason, String) -> Signal<Void, NoError>, changed: @escaping () -> Void) -> ReportAnswer {
    let reasons: [String: ReportReason] = [
        "spam": .spam, "fake": .fake, "violence": .violence, "childAbuse": .childAbuse, "porno": .porno,
        "copyright": .copyright, "drugs": .illegalDrugs, "personalDetails": .personalDetails, "other": .custom,
    ]
    return { option in
        guard case let .record(option) = option, let reason = option["id"]?.asString.flatMap({ reasons[$0] }), let comment = option["text"]?.asString else { return nil }
        return current |> deliverOnMainQueue |> mapToSignal { current -> Signal<Void, NoError> in
            guard current == photoId else {
                changed()
                return .complete()
            }
            return send(reason, comment)
        } |> map { _ in nil } |> then(.single(nil))
    }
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
