import Cocoa
import TelegramTheme

public enum InstantPageMathMode {
    case inline
    case block
}

public struct InstantPageMathRenderResult {
    public let image: NSImage
    public let size: CGSize
    public let ascent: CGFloat
    public let descent: CGFloat
    public init(image: NSImage, size: CGSize, width _: CGFloat, ascent: CGFloat, descent: CGFloat) {
        self.image = image
        self.size = size
        self.ascent = ascent
        self.descent = descent
    }
}

public final class InstantPageMathAttachment: NSObject {
    public let rendered: InstantPageMathRenderResult

    public init(rendered: InstantPageMathRenderResult) {
        self.rendered = rendered
    }
}

func instantPageMathAttachment(latex: String, fontSize: CGFloat, textColor: NSColor, mode: InstantPageMathMode) -> InstantPageMathAttachment? {
    return makeInstantPageMathAttachment(latex: latex, fontSize: fontSize, textColor: textColor, mode: mode, authoring: false)
}

public func instantPageMathAttachmentForAuthoring(latex: String, fontSize: CGFloat, textColor: NSColor, mode: InstantPageMathMode) -> InstantPageMathAttachment? {
    return makeInstantPageMathAttachment(latex: latex, fontSize: fontSize, textColor: textColor, mode: mode, authoring: true)
}

public func instantPageMathImageForAuthoring(latex: String, fontSize: CGFloat, color: CGColor, mode: InstantPageMathMode) -> CGImage? {
    let textColor = NSColor(cgColor: color) ?? theme.colors.text
    return instantPageMathAttachmentForAuthoring(latex: latex, fontSize: fontSize, textColor: textColor, mode: mode)?.rendered.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

private func makeInstantPageMathAttachment(latex: String, fontSize: CGFloat, textColor: NSColor, mode: InstantPageMathMode, authoring: Bool) -> InstantPageMathAttachment? {
    let multiplier: CGFloat = 1.12
    let effectiveFontSize = fontSize * multiplier
    guard let rendered = InstantPageRenderHooks.shared.renderMath(latex, effectiveFontSize, textColor, mode, authoring) else {
        return nil
    }
    return InstantPageMathAttachment(rendered: rendered)
}
