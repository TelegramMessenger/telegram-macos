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
    guard let screen = LoomScreens.controller("report.complicated", context: context,
        state: ["heading": .string(title), "info": info.map(Value.string) ?? .null],
        native: ["title": header, "page": ComplicatedReportPage(data, report)]) as? LoomScreenController else { return }
    if case .comment = data.subject { screen.analyticsScreen = AnalyticsScreen(rawValue: "report.details") }
    let modal = LoomScreenModal(screen, keepsHeaderEdgeVisible: true)
    modal.leftModalHeader = ModalHeaderData(image: theme.icons[.modalClose], handler: { [weak modal] in modal?.close() })
    LoomScreens.present(modal, for: window ?? context.window)
}

private final class ComplicatedReportPage: LoomScreenLibrary {
    private let data: ComplicatedReport
    private let report: (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>
    private var pending: ComplicatedReport?
    private weak var screen: LoomScreenController?

    init(_ data: ComplicatedReport, _ report: @escaping (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>) {
        (self.data, self.report) = (data, report)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        switch data.subject {
        case let .comment(optional, _): screen.state["commentOptional"] = .bool(optional)
        case let .list(options):
            screen.state["options"] = .list(options.map { .string($0.string) })
            screen.libraries = LoomTelegramLibraries.requests { [weak self] in self?.handle($0, $1, $2, options) }
        }
    }

    func attach(_ screen: LoomScreenController) { self.screen = screen }
    func close() { screen?.loomView?.runtime.stopSources() }

    func finish(_ result: Value) {
        guard case let .comment(_, id) = data.subject, let text = result.asString else { return }
        _ = (report(.init(string: text, id: id)) |> take(1)).startStandalone()
    }

    private func handle(_ command: String, _ args: [Value], _ call: LoomCall, _ options: [ComplicatedReport.Report]) {
        guard let screen, let context = screen.account as? any AccountContextProtocol else { return call.reply(.null) }
        if command == "choose", let index = args.first?.asInt, options.indices.contains(index) {
            call.waiveTimeout()
            let reply = report(options[index]) |> deliverOnMainQueue |> map { [weak self] page -> Value in
                self?.pending = page
                guard let page else { return ["received": true] }
                if case .comment = page.subject { return ["received": true, "kind": "comment"] }
                return ["received": true, "kind": "list"]
            }
            call.onCancel((reply |> then(.single(["received": false])) |> take(1) |> deliverOnMainQueue).start(next: { [weak screen] value in
                guard let screen, let modal = screen.hostModal, let window = screen.window,
                      LoomModals.controllers(in: window).contains(where: { $0 === modal }) else { return }
                call.reply(value)
            }).dispose)
            return
        }
        if command == "openPage", let page = pending, let analytics = args.first?.asString,
           let modal = screen.hostModal as? LoomScreenModal, modal.currentPage === screen {
            pending = nil
            guard let next = LoomScreens.controller("report.complicated", environment: screen.environment, account: context,
                state: ["heading": .string(page.title), "info": screen.currentState["info"] ?? .null],
                native: ["title": page.title, "page": ComplicatedReportPage(page, report)]) as? LoomScreenController else { return call.reply(.null) }
            next.analyticsScreen = AnalyticsScreen(rawValue: analytics)
            next.analyticsContext = screen.analyticsContext ?? modal.analyticsContext
            next.hostModal = modal
            next.leftModalHeader = ModalHeaderData(image: theme.icons[.chatNavigationBack], handler: { [weak modal] in modal?.pop(animated: true) }, isCloseButton: false)
            modal.push(next, animated: true)
        }
        call.reply(.null)
    }
}
