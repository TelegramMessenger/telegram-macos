import AppKit
import LoomUI
import ThemeInk
import RichTextEditorCore

@available(macOS 12, *)
final class ButtonTextAttachment: NSTextAttachment {
    let button: ButtonRef
    let label: LoomCoreTextBackend.Label
    let size: CGSize
    private let descent: CGFloat
    let horizontalPadding: CGFloat
    let isTruncated: Bool
    let colors: (fill: NSColor, label: NSColor)

    init(button: ButtonRef, label: LoomCoreTextBackend.Label, size: CGSize,
         descent: CGFloat, horizontalPadding: CGFloat, isTruncated: Bool = false,
         colors: (fill: NSColor, label: NSColor)) {
        self.button = button
        self.label = label
        self.size = size
        self.descent = descent
        self.horizontalPadding = horizontalPadding
        self.isTruncated = isTruncated
        self.colors = colors
        super.init(data: nil, ofType: nil)
        var theme = LoomTheme.light
        theme.colors["editorFill"] = colors.fill.cgColor
        theme.colors["editorLabel"] = colors.label.cgColor
        let bounds = label.size
        self.image = ThemeInk.editorButton.renderIfPossible(state: [
            "w": .double(pillSize.width), "h": .double(pillSize.height), "inset": .double(horizontalPadding),
            "labelWidth": .double(bounds.width), "labelHeight": .double(bounds.height)
        ], theme: theme, labels: ["editor.button.label": label], size: pillSize) { $0.attachmentImage()?.nsImage }
    }

    required convenience init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    private var pillSize: CGSize {
        CGSize(width: max(1.0, size.width), height: max(1.0, size.height))
    }

    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation,
                                   textContainer: NSTextContainer?, proposedLineFragment: CGRect,
                                   position: CGPoint) -> CGRect {
        CGRect(origin: CGPoint(x: 0, y: -descent), size: pillSize)
    }
}

@available(macOS 12, *)
extension NSAttributedString {
    func inlineButton(at offset: Int) -> ButtonRef? {
        guard (0..<length).contains(offset) else { return nil }
        return (attribute(.attachment, at: offset, effectiveRange: nil) as? ButtonTextAttachment)?.button
    }

    func firstInlineButton(where matches: (Int) -> Bool) -> (button: ButtonRef, offset: Int)? {
        var hit: (ButtonRef, Int)?
        enumerateAttribute(.attachment, in: NSRange(location: 0, length: length)) { value, range, stop in
            guard let attachment = value as? ButtonTextAttachment, matches(range.location) else { return }
            hit = (attachment.button, range.location)
            stop.pointee = true
        }
        return hit
    }
}
