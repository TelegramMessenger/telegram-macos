import AppAnalytics
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomTelegram

enum ReportLoomLibrary {
    static func make(context: any AccountContextProtocol, report: @escaping (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementAction("report.openPage") { [weak context] args, call in
            guard let context, let origin = call.origin as? NSView, let parent = LoomScreenController.owner(of: origin),
                  let modal = parent.hostModal as? LoomModalController, modal.currentPage === parent,
                  case let .record(page)? = args.first, let title = page["title"]?.asString else { return }
            let analytics = page["kind"] == .string("comment") ? "report.details" : "report.option"
            var native: [String: Any] = [:]
            if let libraries = parent.libraries {
                native["libraries"] = libraries
            }
            guard let screen = LoomScreens.controller(
                "report.complicated",
                environment: parent.environment,
                account: context,
                state: ["heading": .string(title), "info": parent.currentState["info"] ?? .null, "page": .record(page)],
                native: native,
                onResult: parent.onResult
            ) as? LoomScreenController else { return }
            screen.titleText = title
            screen.analyticsScreen = AnalyticsScreen(rawValue: analytics)
            screen.analyticsContext = parent.analyticsContext ?? modal.analyticsContext
            screen.hostModal = modal
            stopSourcesOnRemoval(screen)
            screen.leftModalHeader = ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak modal] in
                modal?.pop(animated: true)
            }, isCloseButton: false)
            modal.push(screen, animated: true)
        }
        libraries.implementSource("report.request") { [weak context] args, call, update in
            guard let option = args.first, option != .null else {
                update(.null)
                return {}
            }
            let noReply: Value = .record(["received": .bool(false)])
            var cancelled = false
            guard let context, let origin = call.origin as? NSView, let screen = LoomScreenController.owner(of: origin),
                  screen.account === context, let selection = decodeOption(option) else {
                DispatchQueue.main.async {
                    guard !cancelled else { return }
                    update(noReply)
                }
                return { cancelled = true }
            }
            let disposable = MetaDisposable()
            let reply = report(selection) |> map { page in
                Value.record(["received": .bool(true), "page": page.map(encodePage) ?? .null])
            }
            disposable.set((reply |> then(.single(noReply)) |> take(1) |> deliverOnMainQueue).start(next: { [weak screen] value in
                DispatchQueue.main.async {
                    guard !cancelled, let screen, let modal = screen.hostModal, let window = screen.window,
                          activeModalControllers(for: window).contains(where: { $0 === modal }) else { return }
                    update(value)
                }
            }))
            return {
                cancelled = true
                disposable.dispose()
            }
        }
        return libraries
    }

    static func present(context: any AccountContextProtocol, title: String, info: String?, header: String, data: ComplicatedReport,
                        report: @escaping (ComplicatedReport.Report) -> Signal<ComplicatedReport?, NoError>, window: Window?) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return }
        let page = encodePage(data)
        let analytics: String
        if case .comment = data.subject {
            analytics = "report.details"
        } else {
            analytics = "report.reason"
        }
        guard let screen = LoomScreens.controller(
            "report.complicated",
            environment: environment,
            account: context,
            state: ["heading": .string(title), "info": info.map(Value.string) ?? .null, "page": page],
            native: ["report": report],
            onResult: { result in
                if let comment = decodeOption(result) {
                    _ = (report(comment) |> take(1)).startStandalone()
                }
            }
        ) as? LoomScreenController else { return }
        screen.titleText = header
        screen.analyticsScreen = AnalyticsScreen(rawValue: analytics)
        let modal = LoomModalController(screen, keepsHeaderEdgeVisible: true)
        stopSourcesOnRemoval(screen)
        modal.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modal] in
            modal?.close()
        })
        showModal(with: modal, for: window ?? context.window)
    }

    private static func stopSourcesOnRemoval(_ screen: LoomScreenController) {
        screen.onClose = { [weak screen] in
            screen?.loomView?.runtime.stopSources()
        }
    }

    private static func encodePage(_ page: ComplicatedReport) -> Value {
        switch page.subject {
        case let .list(options):
            return .record(["kind": .string("list"), "title": .string(page.title), "options": .list(options.map(encodeOption))])
        case let .comment(optional, id):
            return .record(["kind": .string("comment"), "title": .string(page.title), "optional": .bool(optional), "id": .string(id.base64EncodedString())])
        }
    }

    private static func encodeOption(_ option: ComplicatedReport.Report) -> Value {
        .record(["id": .string(option.id.base64EncodedString()), "text": .string(option.string), "inner": option.inner.map(encodePage) ?? .null])
    }

    private static func decodeOption(_ value: Value) -> ComplicatedReport.Report? {
        guard case let .record(option) = value,
              let id = option["id"]?.asString.flatMap({ Data(base64Encoded: $0) }), let text = option["text"]?.asString else { return nil }
        return .init(string: text, id: id, inner: option["inner"].flatMap(decodePage))
    }

    private static func decodePage(_ value: Value) -> ComplicatedReport? {
        guard case let .record(page) = value, let title = page["title"]?.asString else { return nil }
        switch page["kind"]?.asString {
        case "list":
            guard let options = page["options"]?.asList else { return nil }
            return .init(subject: .list(options.compactMap(decodeOption)), title: title)
        case "comment":
            guard let id = page["id"]?.asString.flatMap({ Data(base64Encoded: $0) }) else { return nil }
            return .init(subject: .comment(optional: page["optional"]?.isTruthy == true, id: id), title: title)
        default:
            return nil
        }
    }
}
