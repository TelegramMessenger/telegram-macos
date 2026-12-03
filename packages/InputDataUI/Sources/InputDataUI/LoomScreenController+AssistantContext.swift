import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

extension LoomScreenController: AssistantContextProviding {
    public func assistantContextTarget(atWindowPoint point: NSPoint) -> AssistantDropTarget? {
        guard isLoaded(), let window = view.window else { return nil }
        let local = view.convert(point, from: nil)
        guard view.bounds.contains(local) else { return nil }
        return makeAssistantContextTarget(window: window, pointInWindow: point)
    }

    public func assistantDefaultContextTarget() -> AssistantDropTarget? {
        guard isLoaded(), let window = view.window else { return nil }
        return makeAssistantContextTarget(window: window, pointInWindow: nil)
    }

    private func makeAssistantContextTarget(window: NSWindow, pointInWindow: NSPoint?) -> AssistantDropTarget {
        let resolvedTitle = assistantScreenTitle()
        let id = screenId ?? resolvedTitle
        let isSettings = id.lowercased().hasPrefix("settings.") || resolvedTitle.lowercased().contains("settings")
        let zone: AssistantContextZone = isSettings ? .settings : .loomScreen
        let rect = view.convert(view.bounds, to: nil)
        let targetKey = "loom-screen:\(id)"
        var metadata: [String: String] = ["screenId": id, "title": resolvedTitle]
        if let pointInWindow, let hovered = assistantHoveredText(atWindowPoint: pointInWindow) {
            metadata["focusedText"] = hovered
        }
        return AssistantDropTarget(
            id: targetKey,
            zone: zone,
            chipLabel: resolvedTitle,
            title: resolvedTitle,
            symbol: zone.defaultSymbol,
            highlightRectInWindow: rect,
            cornerRadius: isModalScreen || hostModal != nil ? 12 : 10,
            view: view,
            window: window,
            conversationKey: targetKey,
            metadata: metadata,
            contextSummary: { [weak self] in
                self?.buildAssistantScreenContext(focusedText: metadata["focusedText"])
            }
        )
    }

    private func assistantScreenTitle() -> String {
        if let key = document.meta["assistantTitle"]?.asString, !key.isEmpty {
            let named = environment.context.localize(key).trimmingCharacters(in: .whitespacesAndNewlines)
            if !named.isEmpty { return named }
        }
        let raw = defaultBarTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty { return raw }
        if let id = screenId, !id.isEmpty { return id }
        return "Screen"
    }

    private func assistantHoveredText(atWindowPoint point: NSPoint) -> String? {
        guard document.meta["sensitive"]?.isTruthy != true, let loomView else { return nil }
        let local = loomView.convert(point, from: nil)
        guard let element = loomView.deepestRenderedElement(at: local, where: { _ in true }) else { return nil }
        let text = element.style.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            return String(text.prefix(120))
        }
        let label = element.style.accessibilityLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty {
            return String(label.prefix(120))
        }
        if !element.style.id.isEmpty {
            return element.style.id
        }
        return nil
    }

    private func buildAssistantScreenContext(focusedText: String?) -> String? {
        guard isLoaded(), view.window != nil else { return nil }
        let title = assistantScreenTitle()
        let id = screenId ?? "custom"
        var lines: [String] = [
            "[Attached Telegram Loom screen]",
            "Screen: \(title) (\(id))"
        ]
        if document.meta["sensitive"]?.isTruthy == true {
            lines.append("Content redacted: this screen is marked sensitive.")
            return lines.joined(separator: "\n")
        }
        if let focusedText, !focusedText.isEmpty {
            lines.append("Focused element: \(focusedText)")
        }
        let state = currentState
        if !state.isEmpty {
            let summary = state.keys.sorted().prefix(16).map { key -> String in
                let raw = "\(state[key] ?? .null)"
                return "\(key)=\(String(raw.prefix(80)))"
            }
            lines.append("Visible state: " + summary.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }
}

extension LoomModalController: AssistantContextProviding {
    public func assistantContextTarget(atWindowPoint point: NSPoint) -> AssistantDropTarget? {
        if let provider = currentPage as? AssistantContextProviding,
           let target = provider.assistantContextTarget(atWindowPoint: point) {
            return target
        }
        return screen.assistantContextTarget(atWindowPoint: point)
    }

    public func assistantDefaultContextTarget() -> AssistantDropTarget? {
        if let provider = currentPage as? AssistantContextProviding,
           let target = provider.assistantDefaultContextTarget() {
            return target
        }
        return screen.assistantDefaultContextTarget()
    }
}
