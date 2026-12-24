import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import LoomTelegram
import SwiftSignalKit
import TelegramContext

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

public func showComplicatedReport(context: any AccountContextProtocol, title: String, info: String?, header: String, data: ComplicatedReport, report: @escaping (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>, window: PlatformWindow? = nil) {
    _ = LoomScreens.present(
        "report.complicated",
        context: context,
        state: ["title": .string(header), "heading": .string(title), "info": info.map(Value.string) ?? .null, "page": encodeReportPage(data)],
        native: ["title": header, "report": report],
        window: window,
        onResult: { result in
            if let comment = decodeReportOption(result) {
                _ = (report(comment) |> take(1)).startStandalone()
            }
        }
    )
}

final class ComplicatedReportSession: LoomBoundLibrary {
    private let context: any AccountContextProtocol
    private let report: (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let report = arguments.native("report", as: ((ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>).self) else { return nil }
        self.context = context
        self.report = report
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.libraries = complicatedReportRequests(context: context, report: report)
    }
}

private func complicatedReportRequests(context: any AccountContextProtocol, report: @escaping (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>) -> LoomLibraries {
    LoomTelegramLibraries.requests { [weak context] command, args, call in
        let noReply: Value = .record(["received": .bool(false)])
        guard command == "choose", let context, let screen = call.ownerScreen, screen.account === context,
              let selection = args.first.flatMap(decodeReportOption) else { return call.reply(noReply) }
        call.waiveTimeout()
        let reply = report(selection) |> map { page in
            (page != nil, Value.record(["received": .bool(true), "page": page.map(encodeReportPage) ?? .null]))
        }
        call.onCancel((reply |> then(.single((false, noReply))) |> take(1) |> deliverOnMainQueue).start(next: { [weak screen] opensPage, value in
            guard let screen, let modal = screen.pageHost ?? screen.hostModal, let window = screen.window,
                  LoomModals.controllers(in: window).contains(where: { $0 === modal }) else { return }
            call.reply(opensPage && modal.currentPage !== screen ? noReply : value)
        }).dispose)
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
