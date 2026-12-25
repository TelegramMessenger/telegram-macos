import HTMLBubblePolicy
import TelegramCore
import WidgetSandbox

extension HTMLWidgetStops {
    static let hostStops = [WidgetHost.backlogReason, WidgetHost.mainTimeReason]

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
