import Foundation
import MiniAppSecurity

package enum MiniAppChromeRules {
    private static let allowedHeaderColorKeys: Set<String> = ["bg_color", "secondary_bg_color"]

    @discardableResult
    package static func applyBackgroundColor(_ payload: [String: Any]?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        guard let value = payload?["color"] as? String, let color = parseColor(value) else { return false }
        state.backgroundColor = color
        return true
    }

    @discardableResult
    package static func applyHeaderColor(_ payload: [String: Any]?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        guard let payload else { return false }
        if let colorKey = payload["color_key"] as? String, allowedHeaderColorKeys.contains(colorKey) {
            state.headerColorKey = colorKey; state.headerColor = nil
            return true
        }
        if let colorValue = payload["color"] as? String, let color = parseColor(colorValue) {
            state.headerColor = color; state.headerColorKey = nil
            return true
        }
        return false
    }

    @discardableResult
    package static func applyBottomBarColor(_ payload: [String: Any]?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        guard let value = payload?["color"] as? String, let color = parseColor(value) else { return false }
        state.bottomBarColor = color
        return true
    }

    package static func bottomButton(priority: WebpageModalState.ButtonState.Priority, payload: [String: Any]?, parseColor: (String) -> String?) -> WebpageModalState.ButtonState? {
        guard let payload, var isVisible = MiniAppBridgeRules.strictBool(payload["is_visible"]) else { return nil }
        let text = payload["text"] as? String
        if (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { isVisible = false }
        return WebpageModalState.ButtonState(
            priority: priority, text: text,
            backgroundColor: (payload["color"] as? String).flatMap(parseColor),
            textColor: (payload["text_color"] as? String).flatMap(parseColor),
            isVisible: isVisible,
            isActive: MiniAppBridgeRules.strictBool(payload["is_active"]) ?? true,
            isLoading: MiniAppBridgeRules.strictBool(payload["is_progress_visible"]) ?? false,
            isShining: MiniAppBridgeRules.strictBool(payload["has_shine_effect"]) ?? false,
            position: priority == .secondary ? (payload["position"] as? String).flatMap(WebpageModalState.ButtonState.Position.init(rawValue:)) : nil
        )
    }

    @discardableResult
    package static func applyBottomButton(_ priority: WebpageModalState.ButtonState.Priority, payload: [String: Any]?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        guard let button = bottomButton(priority: priority, payload: payload, parseColor: parseColor) else { return false }
        if priority == .main { state.main = button } else { state.secondary = button }
        return true
    }

    package static func visibleButtonText(_ button: WebpageModalState.ButtonState?) -> String? {
        guard let button, button.isVisible, let text = button.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    package static func canPress(_ button: WebpageModalState.ButtonState?) -> Bool {
        guard let button, button.isActive else { return false }
        return visibleButtonText(button) != nil
    }

    package static func nextBackButton(_ payload: [String: Any]?, current: Bool) -> Bool? {
        guard let isVisible = MiniAppBridgeRules.strictBool(payload?["is_visible"]), isVisible != current else { return nil }
        return isVisible
    }

    @discardableResult
    package static func applySettingsButton(_ payload: [String: Any]?, to state: inout WebpageModalState) -> Bool {
        guard let isVisible = MiniAppBridgeRules.strictBool(payload?["is_visible"]) else { return false }
        state.hasSettings = isVisible
        return true
    }

    @discardableResult
    package static func applyClosingBehavior(_ payload: [String: Any]?, to state: inout WebpageModalState) -> Bool {
        guard let needConfirmation = MiniAppBridgeRules.strictBool(payload?["need_confirmation"]) else { return false }
        state.needConfirmation = needConfirmation
        return true
    }
}
