import AppKit
import LoomUI
import TGUIKit

final class LoomModalHeaderCaptionView: Control, ModalHeaderCaption {
    private let caption = LoomAttributedText(frame: .zero, alignment: .natural, usesNativeFontSmoothing: true)
    private var content: (text: NSAttributedString, lineLimit: Int, alignment: TextSystem.AttributedTextAlignment)?
    private var spokenText: String?

    var view: View { self }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        userInteractionEnabled = false
        layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            clipsToBounds = false
        }
        addSubview(caption)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ text: NSAttributedString, lineLimit: Int, alignment: NSTextAlignment) {
        content = (text, lineLimit, alignment == .center ? .center : .natural)
        let spoken = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(text))
        spokenText = spoken.isEmpty ? nil : spoken
    }

    func measure(width: CGFloat) {
        guard let content else { return }
        let filter = presentation.contentFilter
        caption.setContentFilter(filter.isIdentity ? nil : LoomHostTextContentFilter(id: filter, applyBGRA: filter.applyBGRA))
        caption.update(content.text, width: width, lineLimit: content.lineLimit, alignment: content.alignment)
        setFrameSize(caption.frame.size)
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !isAccessibilityDecorative && !TGUIKitAccessibility.isVisuallyHidden(self) && spokenText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { spokenText }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress), TGUIKitAccessibility.isEnabled { return false }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}
