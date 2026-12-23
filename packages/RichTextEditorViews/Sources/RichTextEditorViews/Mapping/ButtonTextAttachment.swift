import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import ThemeInk
import RichTextEditorCore

@available(macOS 12, *)
final class ButtonTextAttachment: PlatformTextAttachment {
    let button: ButtonRef
    let label: LoomCoreTextBackend.Label
    let size: CGSize
    private let descent: CGFloat
    private let pillSize: CGSize
    let horizontalPadding: CGFloat
    let isTruncated: Bool
    let colors: (fill: PlatformColor, label: PlatformColor)
    let attachmentImage: AnyObject?

    init(button: ButtonRef, label: LoomCoreTextBackend.Label, size: CGSize,
         descent: CGFloat, horizontalPadding: CGFloat, isTruncated: Bool = false,
         colors: (fill: PlatformColor, label: PlatformColor)) {
        self.button = button
        self.label = label
        self.size = size
        self.descent = descent
        self.horizontalPadding = horizontalPadding
        self.isTruncated = isTruncated
        self.colors = colors
        let pill = CGSize(width: max(1.0, size.width), height: max(1.0, size.height))
        pillSize = pill
        var theme = LoomTheme.light
        theme.colors["editorFill"] = colors.fill.cgColor
        theme.colors["editorLabel"] = colors.label.cgColor
        let bounds = label.size
        attachmentImage = ThemeInk.editorButton.renderIfPossible(state: [
            "w": .double(pill.width), "h": .double(pill.height), "inset": .double(horizontalPadding),
            "labelWidth": .double(bounds.width), "labelHeight": .double(bounds.height)
        ], theme: theme, labels: ["editor.button.label": label], size: pill) { $0.attachmentImage()?.nsImage }
    }

    func attachmentBounds(for _: [NSAttributedString.Key: Any]) -> CGRect {
        CGRect(origin: CGPoint(x: 0, y: -descent), size: pillSize)
    }
}
