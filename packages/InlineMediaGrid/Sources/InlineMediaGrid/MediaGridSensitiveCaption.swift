import Cocoa
import LoomUI
import TGUIKit

final class MediaGridSensitiveCaption: Control {
    private let caption = LoomAttributedText(frame: .zero, alignment: .natural, usesNativeFontSmoothing: true)
    private var spokenText = ""

    init(_ text: NSAttributedString, width: CGFloat = .greatestFiniteMagnitude) {
        super.init(frame: .zero)
        userInteractionEnabled = false
        if #available(macOS 14.0, *) {
            clipsToBounds = false
        }
        layer?.masksToBounds = false
        addSubview(caption)
        updateContentFilter()
        update(text, width: width)
    }

    func update(_ text: NSAttributedString, width: CGFloat) {
        spokenText = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
        caption.update(text, width: width, lineLimit: 0)
        setFrameSize(caption.frame.size)
    }

    func resize(_ width: CGFloat) {
        caption.resize(width)
        setFrameSize(caption.frame.size)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateContentFilter()
    }

    private func updateContentFilter() {
        let filter = presentation.contentFilter
        caption.setContentFilter(filter.isIdentity ? nil : LoomHostTextContentFilter(id: filter, applyBGRA: filter.applyBGRA))
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && !spokenText.isEmpty
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityLabel() -> String? { nil }

    override func accessibilityValue() -> Any? { spokenText.isEmpty ? nil : spokenText }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) {
            return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}
