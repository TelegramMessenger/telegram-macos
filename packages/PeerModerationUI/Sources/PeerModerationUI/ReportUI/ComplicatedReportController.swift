import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomAppKit
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramTheme

public struct ComplicatedReport : Equatable {
    public enum Subject : Equatable {
        case list([Report])
        case comment(optional: Bool, id: Data)
    }
    public struct Report : Equatable {
        public var string: String
        public var id: Data
        public var inner: ComplicatedReport?
        public init(string: String, id: Data, inner: ComplicatedReport? = nil) {
            self.string = string
            self.id = id
            self.inner = inner
        }
    }
    public var subject: Subject
    public var title: String
    public init(subject: Subject, title: String) {
        self.subject = subject
        self.title = title
    }
}

public func showComplicatedReport(context: any AccountContextProtocol, title: String, info: String?, header: String, data: ComplicatedReport, report: @escaping (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>, window: Window? = nil) {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
    let analytics: String
    if case .comment = data.subject { analytics = "report.details" } else { analytics = "report.reason" }
    let libraries = makeComplicatedReportRequests(context: context, report: report)
    guard let screen = LoomScreens.make(
        .bundled(id: "report.complicated", bundle: .module),
        environment: environment,
        account: context,
        state: ["heading": .string(title), "info": info.map(Value.string) ?? .null, "page": encodeReportPage(data)],
        libraries: libraries,
        onResult: { result in
            if let comment = decodeReportOption(result) {
                _ = (report(comment) |> take(1)).startStandalone()
            }
        }
    ) as? LoomScreenController else { return }
    screen.titleText = header
    screen.analyticsScreen = AnalyticsScreen(rawValue: analytics)
    let modal = LoomScreenModal(screen, keepsHeaderEdgeVisible: true)
    screen.onClose = { [weak screen] in screen?.loomView?.runtime.stopSources() }
    modal.leftModalHeader = ModalHeaderData(image: theme.icons[.modalClose], handler: { [weak modal] in modal?.close() })
    LoomScreens.present(modal, for: window ?? context.window)
}

private func makeComplicatedReportRequests(context: any AccountContextProtocol, report: @escaping (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>) -> LoomLibraries {
    LoomTelegramLibraries.requests { [weak context] command, args, call in
        guard let context, let screen = call.ownerScreen else { return call.reply(.null) }
        if command == "choose", let option = args.first {
            let noReply: Value = .record(["received": .bool(false)])
            guard screen.account === context, let selection = decodeReportOption(option) else { return call.reply(noReply) }
            call.waiveTimeout()
            let reply = report(selection) |> map { page in
                Value.record(["received": .bool(true), "page": page.map(encodeReportPage) ?? .null])
            }
            call.onCancel((reply |> then(.single(noReply)) |> take(1) |> deliverOnMainQueue).start(next: { [weak screen] value in
                guard let screen, let modal = screen.hostModal, let window = screen.window,
                      LoomModals.controllers(in: window).contains(where: { $0 === modal }) else { return }
                call.reply(value)
            }).dispose)
        } else if command == "openPage", case let .record(page)? = args.first, let title = page["title"]?.asString,
                  let modal = screen.hostModal as? LoomScreenModal, modal.currentPage === screen {
            let analytics = page["kind"] == .string("comment") ? "report.details" : "report.option"
            let libraries = makeComplicatedReportRequests(context: context, report: report)
            guard let next = LoomScreens.make(
                .bundled(id: "report.complicated", bundle: .module),
                environment: screen.environment,
                account: context,
                state: ["heading": .string(title), "info": screen.currentState["info"] ?? .null, "page": .record(page)],
                libraries: libraries,
                onResult: screen.onResult
            ) as? LoomScreenController else { return call.reply(.null) }
            next.titleText = title
            next.analyticsScreen = AnalyticsScreen(rawValue: analytics)
            next.analyticsContext = screen.analyticsContext ?? modal.analyticsContext
            next.hostModal = modal
            next.onClose = { [weak next] in next?.loomView?.runtime.stopSources() }
            next.leftModalHeader = ModalHeaderData(image: theme.icons[.chatNavigationBack], handler: { [weak modal] in modal?.pop(animated: true) }, isCloseButton: false)
            modal.push(next, animated: true)
            call.reply(.null)
        } else {
            call.reply(.null)
        }
    }
}

private func encodeReportPage(_ page: ComplicatedReport) -> Value {
    switch page.subject {
    case let .list(options):
        return .record(["kind": .string("list"), "title": .string(page.title), "options": .list(options.map(encodeReportOption))])
    case let .comment(optional, id):
        return .record(["kind": .string("comment"), "title": .string(page.title), "optional": .bool(optional), "id": .string(id.base64EncodedString())])
    }
}

private func encodeReportOption(_ option: ComplicatedReport.Report) -> Value {
    .record(["id": .string(option.id.base64EncodedString()), "text": .string(option.string), "inner": option.inner.map(encodeReportPage) ?? .null])
}

private func decodeReportOption(_ value: Value) -> ComplicatedReport.Report? {
    guard case let .record(option) = value,
          let id = option["id"]?.asString.flatMap({ Data(base64Encoded: $0) }), let text = option["text"]?.asString else { return nil }
    return .init(string: text, id: id, inner: option["inner"].flatMap(decodeReportPage))
}

private func decodeReportPage(_ value: Value) -> ComplicatedReport? {
    guard case let .record(page) = value, let title = page["title"]?.asString else { return nil }
    switch page["kind"]?.asString {
    case "list":
        guard let options = page["options"]?.asList else { return nil }
        return .init(subject: .list(options.compactMap(decodeReportOption)), title: title)
    case "comment":
        guard let id = page["id"]?.asString.flatMap({ Data(base64Encoded: $0) }) else { return nil }
        return .init(subject: .comment(optional: page["optional"]?.isTruthy == true, id: id), title: title)
    default:
        return nil
    }
}
