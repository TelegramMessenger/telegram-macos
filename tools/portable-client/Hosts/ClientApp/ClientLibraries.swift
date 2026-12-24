import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices

public typealias NSWindow = AnyObject
public protocol LoomScreenLibrary: AnyObject {}

final class ClientLibraries: ScreenLibraries {
    private static let day = formatter("MMM d, yyyy"), clock = formatter("HH:mm")

    private let backend: (LoomAppDataScope) -> (any LoomAppDataBackend)?
    private let extend: (LoomLibraries) -> Void
    private weak var app: ClientApp?
    weak var screen: Screen?

    init(_ app: ClientApp, backend: @escaping (LoomAppDataScope) -> (any LoomAppDataBackend)?, extend: @escaping (LoomLibraries) -> Void) {
        self.app = app
        self.backend = backend
        self.extend = extend
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let made = DateFormatter()
        made.locale = SystemLanguage.current.locale
        made.dateFormat = format
        return made
    }

    func libraries(_ registry: LoomLibraries, for document: Document) -> LoomLibraries {
        let result = LoomLibraries().merged(with: registry)
        let missing = Set(result.unimplemented)
        for name in document.functions where missing.contains(name) {
            for function in result.functions(named: name) {
                switch function.kind {
                case .pure: result.implement(name) { _ in .null }
                case .action: result.implementAction(name) { _, _ in Log.note("no action: \(name)") }
                case .source: result.implementSource(name) { _, _, emit in
                    emit(.null)
                    return {}
                }
                case .async: break
                }
            }
        }
        LoomAppData.install(result, qrMatrix: { _ in .null }, formatPhone: ClientPhone.format, formatDay: { [weak self] in
            Calendar.current.isDateInToday($0) ? self?.app?.strings.localized("Date.Today") ?? "" : Self.day.string(from: $0)
        }, shortTime: Self.clock.string, backend: { [weak self] _, scope in self?.backend(scope) })
        dialogs(result)
        extend(result)
        return result
    }

    private func dialogs(_ result: LoomLibraries) {
        func text(_ arguments: [Value], _ index: Int) -> String { arguments.indices.contains(index) ? arguments[index].asString ?? "" : "" }
        func flag(_ arguments: [Value], _ index: Int) -> Bool { arguments.indices.contains(index) && arguments[index].isTruthy }
        func confirm(_ arguments: [Value], _ done: @escaping (String) -> Void) {
            app?.ask(ClientDialog(title: text(arguments, 0), text: text(arguments, 1), ok: text(arguments, 2), cancel: text(arguments, 4), destructive: flag(arguments, 3)), done)
        }
        result.implementAction("ui.confirm") { arguments, call in
            confirm(Array(arguments.dropFirst())) { if $0 == "ok" { call.send(arguments.first?.asString ?? "", []) } }
        }
        result.implementAsync("ui.confirm") { arguments, call in
            confirm(arguments) { call.reply(.bool($0 == "ok")) }
        }
        result.implementAsync("ui.ask") { [weak self] arguments, call in
            let spec = arguments.first?.fields ?? [:]
            func field(_ name: String) -> String { spec[name]?.asString ?? "" }
            let dialog = ClientDialog(title: field("title"), text: field("text"), ok: field("ok"), cancel: field("cancel"), third: field("third"),
                                      single: spec["single"]?.isTruthy == true, destructive: spec["destructive"]?.isTruthy == true)
            self?.app?.ask(dialog) { call.reply(["button": .string($0), "ok": .bool($0 != "cancel")]) }
        }
        result.implementAction("ui.info") { [weak self] arguments, _ in
            self?.app?.ask(ClientDialog(text: text(arguments, 0), single: true)) { _ in }
        }
        result.implementAction("ui.alert") { [weak self] arguments, call in
            let event = text(arguments, 2)
            self?.app?.ask(ClientDialog(text: text(arguments, 0), ok: text(arguments, 1), single: event.isEmpty)) { answer in
                if !event.isEmpty, answer == "ok" { call.send(event, []) }
            }
        }
        result.implementAction("ui.menu") { [weak self] arguments, call in
            self?.app?.choose(arguments.count > 1 ? arguments[1].asList ?? [] : []) { call.send(arguments.first?.asString ?? "", [$0]) }
        }
        result.implementAction("ui.focus") { [weak self] arguments, _ in
            self?.screen?.focus(on: text(arguments, 0), selectAll: flag(arguments, 1))
        }
        result.implementAction("ui.shake") { [weak self] arguments, _ in
            self?.screen?.focus(on: text(arguments, 0), selectAll: true)
        }
        result.implementAction("ui.toast") { [weak self] arguments, _ in
            self?.app?.ask(ClientDialog(title: text(arguments, 1), text: text(arguments, 0), single: true)) { _ in }
        }
        for name in ["navigate.external", "navigate.url"] {
            result.implementAction(name) { [weak self] arguments, _ in if let url = Self.address(text(arguments, 0)) { self?.app?.visit(url) } }
        }
    }

    static func address(_ link: String) -> String? {
        let url = link.contains("://") ? link : "https://" + link
        return url.hasPrefix("https://") ? url : nil
    }
}

struct ClientDialog {
    var title = ""
    var text = ""
    var ok = ""
    var cancel = ""
    var third = ""
    var single = false
    var destructive = false
}
