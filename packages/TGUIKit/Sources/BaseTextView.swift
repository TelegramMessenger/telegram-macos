import AppKit

open class BaseTextView: NSTextView {
    @objc open var allowsWritingToolsAffordance: Bool {
        return false
    }

    private var storedAccessibilityLabel: String?
    private var storedAccessibilityPlaceholder: String?

    open override func setAccessibilityLabel(_ accessibilityLabel: String?) {
        storedAccessibilityLabel = accessibilityLabel
    }

    open override func accessibilityLabel() -> String? {
        return storedAccessibilityLabel ?? super.accessibilityLabel()
    }

    open override func setAccessibilityPlaceholderValue(_ accessibilityPlaceholderValue: String?) {
        storedAccessibilityPlaceholder = accessibilityPlaceholderValue
    }

    open override func accessibilityPlaceholderValue() -> String? {
        return storedAccessibilityPlaceholder ?? super.accessibilityPlaceholderValue()
    }
}
