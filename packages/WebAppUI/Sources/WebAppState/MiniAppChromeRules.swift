import Foundation
import MiniAppSecurity

package enum MiniAppChromeRules {
    private static let allowedHeaderColorKeys: Set<String> = ["bg_color", "secondary_bg_color"]

    @discardableResult
    package static func applyBackgroundColor(_ payload: MiniAppPayload?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        guard let value = payload?.string("color"), let color = parseColor(value) else { return false }
        state.backgroundColor = color; return true
    }
    @discardableResult
    package static func applyBackgroundColor(_ payload: [String: Any]?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        applyBackgroundColor(MiniAppPayload(dictionary: payload), to: &state, parseColor: parseColor)
    }

    @discardableResult
    package static func applyHeaderColor(_ payload: MiniAppPayload?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        guard let payload else { return false }
        if let colorKey = payload.string("color_key"), allowedHeaderColorKeys.contains(colorKey) {
            state.headerColorKey = colorKey; state.headerColor = nil; return true
        }
        if let colorValue = payload.string("color"), let color = parseColor(colorValue) {
            state.headerColor = color; state.headerColorKey = nil; return true
        }
        return false
    }
    @discardableResult
    package static func applyHeaderColor(_ payload: [String: Any]?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        applyHeaderColor(MiniAppPayload(dictionary: payload), to: &state, parseColor: parseColor)
    }

    @discardableResult
    package static func applyBottomBarColor(_ payload: MiniAppPayload?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        guard let value = payload?.string("color"), let color = parseColor(value) else { return false }
        state.bottomBarColor = color; return true
    }
    @discardableResult
    package static func applyBottomBarColor(_ payload: [String: Any]?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        applyBottomBarColor(MiniAppPayload(dictionary: payload), to: &state, parseColor: parseColor)
    }

    package static func bottomButton(priority: WebpageModalState.ButtonState.Priority, payload: MiniAppPayload?, parseColor: (String) -> String?) -> WebpageModalState.ButtonState? {
        guard let payload, var isVisible = payload.bool("is_visible") else { return nil }
        let text = payload.string("text")
        if (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { isVisible = false }
        return WebpageModalState.ButtonState(
            priority: priority, text: text,
            backgroundColor: payload.string("color").flatMap(parseColor),
            textColor: payload.string("text_color").flatMap(parseColor),
            isVisible: isVisible,
            isActive: payload.bool("is_active") ?? true,
            isLoading: payload.bool("is_progress_visible") ?? false,
            isShining: payload.bool("has_shine_effect") ?? false,
            position: priority == .secondary ? payload.string("position").flatMap(WebpageModalState.ButtonState.Position.init(rawValue:)) : nil
        )
    }
    package static func bottomButton(priority: WebpageModalState.ButtonState.Priority, payload: [String: Any]?, parseColor: (String) -> String?) -> WebpageModalState.ButtonState? {
        bottomButton(priority: priority, payload: MiniAppPayload(dictionary: payload), parseColor: parseColor)
    }

    @discardableResult
    package static func applyBottomButton(_ priority: WebpageModalState.ButtonState.Priority, payload: MiniAppPayload?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        guard let button = bottomButton(priority: priority, payload: payload, parseColor: parseColor) else { return false }
        if priority == .main { state.main = button } else { state.secondary = button }
        return true
    }
    @discardableResult
    package static func applyBottomButton(_ priority: WebpageModalState.ButtonState.Priority, payload: [String: Any]?, to state: inout WebpageModalState, parseColor: (String) -> String?) -> Bool {
        applyBottomButton(priority, payload: MiniAppPayload(dictionary: payload), to: &state, parseColor: parseColor)
    }

    package static func visibleButtonText(_ button: WebpageModalState.ButtonState?) -> String? {
        guard let button, button.isVisible, let text = button.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    package static func canPress(_ button: WebpageModalState.ButtonState?) -> Bool {
        guard let button, button.isActive else { return false }
        return visibleButtonText(button) != nil
    }

    package static func nextBackButton(_ payload: MiniAppPayload?, current: Bool) -> Bool? {
        guard let isVisible = payload?.bool("is_visible"), isVisible != current else { return nil }
        return isVisible
    }
    package static func nextBackButton(_ payload: [String: Any]?, current: Bool) -> Bool? {
        nextBackButton(MiniAppPayload(dictionary: payload), current: current)
    }

    @discardableResult
    package static func applySettingsButton(_ payload: MiniAppPayload?, to state: inout WebpageModalState) -> Bool {
        guard let isVisible = payload?.bool("is_visible") else { return false }
        state.hasSettings = isVisible; return true
    }
    @discardableResult
    package static func applySettingsButton(_ payload: [String: Any]?, to state: inout WebpageModalState) -> Bool {
        applySettingsButton(MiniAppPayload(dictionary: payload), to: &state)
    }

    @discardableResult
    package static func applyClosingBehavior(_ payload: MiniAppPayload?, to state: inout WebpageModalState) -> Bool {
        guard let needConfirmation = payload?.bool("need_confirmation") else { return false }
        state.needConfirmation = needConfirmation; return true
    }
    @discardableResult
    package static func applyClosingBehavior(_ payload: [String: Any]?, to state: inout WebpageModalState) -> Bool {
        applyClosingBehavior(MiniAppPayload(dictionary: payload), to: &state)
    }
}
