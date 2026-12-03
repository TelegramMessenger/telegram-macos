import Foundation
import TelegramCore
import WidgetSandbox

enum HTMLWidgetStops {
    static let engineProcessEnded = "the widget engine process ended"
    static let engineRestartWindow: CFTimeInterval = 60
    static let engineRestartLimit = 3

    static func needsScript(_ html: String) -> Bool {
        return html.range(of: #"<script\b|\son[a-z]+\s*="#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static let engineRestartBudgetExceeded = "the widget engine restart budget was exceeded"
    static let engineContentQuarantined = "the widget content is quarantined"

    static func isEngineLoss(_ reason: String?) -> Bool {
        return reason == engineProcessEnded || reason == WidgetHost.backlogReason || reason == WidgetHost.mainTimeReason
    }

    static func isServiceStop(_ reason: String?) -> Bool {
        return reason == engineProcessEnded || reason == engineRestartBudgetExceeded || reason == engineContentQuarantined
    }

    static func allowsEngineRestart(after restarts: [CFTimeInterval], now: CFTimeInterval) -> Bool {
        return restarts.filter { now - $0 < engineRestartWindow }.count < engineRestartLimit
    }

    enum DeathOutcome {
        case restart
        case suspend
        case crash
    }

    static func outcome(of reason: String?, restarts: [CFTimeInterval], now: CFTimeInterval) -> DeathOutcome {
        if isEngineLoss(reason), allowsEngineRestart(after: restarts, now: now) {
            return .restart
        }
        if isServiceStop(reason) {
            return .suspend
        }
        return .crash
    }

    static func describe(_ diagnostics: WidgetDiagnostics, widget: String) -> String {
        let diags = diagnostics.diags.map { kind, value in
            "\(kind)×\(value.count)\(value.details.last.map { " (\(String($0.prefix(120))))" } ?? "")"
        }.sorted().joined(separator: ", ")
        let errors = diagnostics.logs.filter { $0.level == "error" }.suffix(2).map { String($0.text.prefix(160)) }
        var text = "\(widget) stopped: \(diagnostics.dead ?? "-"); loaded=\(diagnostics.loaded) rendered=\(diagnostics.rendered) nodes=\(diagnostics.nodes)"
        if !diags.isEmpty {
            text += " diags: \(diags)"
        }
        if !errors.isEmpty {
            text += " errors: \(errors.joined(separator: " | "))"
        }
        return text
    }

    static func log(_ text: String) {
        Logger.shared.log("Widget", text)
    }
}
