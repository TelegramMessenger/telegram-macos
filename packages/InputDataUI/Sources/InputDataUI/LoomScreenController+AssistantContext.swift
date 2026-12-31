import Foundation
import LoomUI
import PlatformServices

extension LoomScreenController: AssistantContextProviding {
    public func assistantContextTarget(atWindowPoint point: CGPoint) -> AssistantDropTarget? {
        guard isLoaded(), let window = view.window, view.bounds.contains(view.convert(point, from: nil)) else { return nil }
        let title = assistantScreenTitle(), id = screenId ?? title
        let zone: AssistantContextZone = id.lowercased().hasPrefix("settings.") || title.lowercased().contains("settings") ? .settings : .loomScreen
        let targetKey = "loom-screen:\(id)"
        var metadata = ["screenId": id, "title": title]
        if let hovered = assistantHoveredText(atWindowPoint: point) { metadata["focusedText"] = hovered }
        return AssistantDropTarget(
            id: targetKey, zone: zone, chipLabel: title, title: title, symbol: zone.defaultSymbol,
            highlightRectInWindow: view.convert(view.bounds, to: nil), cornerRadius: isModalScreen || hostModal != nil ? 12 : 10,
            view: view, window: window, conversationKey: targetKey, metadata: metadata,
            contextSummary: { [weak self] in self?.buildAssistantScreenContext(focusedText: metadata["focusedText"]) }
        )
    }

    private func assistantScreenTitle() -> String {
        let candidates = [document.meta["assistantTitle"]?.asString.flatMap { $0.isEmpty ? nil : environment.context.localize($0) }, defaultBarTitle, screenId]
        return candidates.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? "Screen"
    }

    private func assistantHoveredText(atWindowPoint point: CGPoint) -> String? {
        guard document.meta["sensitive"]?.isTruthy != true, let page = platformView, let window = page.window else { return nil }
        let reader = Platform.current.accessibility, target = window.convertToScreen(CGRect(origin: point, size: .zero)).origin
        func spoken(in parent: Any) -> String? {
            reader.children(of: parent).reversed().lazy.filter { reader.screenFrame(of: $0).contains(target) }.compactMap { child in
                spoken(in: child) ?? reader.spokenText(of: child)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }.first { !$0.isEmpty }.map { String($0.prefix(120)) }
        }
        return spoken(in: page)
    }

    private func buildAssistantScreenContext(focusedText: String?) -> String? {
        guard isLoaded(), view.window != nil else { return nil }
        var lines = ["[Attached Telegram Loom screen]", "Screen: \(assistantScreenTitle()) (\(screenId ?? "custom"))"]
        if document.meta["sensitive"]?.isTruthy == true {
            return (lines + ["Content redacted: this screen is marked sensitive."]).joined(separator: "\n")
        }
        if let focusedText, !focusedText.isEmpty { lines.append("Focused element: \(focusedText)") }
        let state = currentState
        if !state.isEmpty {
            lines.append("Visible state: " + state.keys.sorted().prefix(16).map { "\($0)=\(String("\(state[$0] ?? .null)".prefix(80)))" }.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }
}

extension LoomScreenModal: AssistantContextProviding {
    public func assistantContextTarget(atWindowPoint point: CGPoint) -> AssistantDropTarget? {
        currentPage.assistantContextTarget(atWindowPoint: point) ?? screen.assistantContextTarget(atWindowPoint: point)
    }
}
