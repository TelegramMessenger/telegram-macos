import LoomCore; import Colors; import Foundation; import LoomUI
import Postbox

protocol InstantPageStoredFormula: Media {
    var latex: String { get }
    func attachment(fontSize: CGFloat, textColor: PlatformColor) -> InstantPageMathAttachment?
}

public func instantPageFormulaLatex(in media: Media?) -> String? {
    (media as? InstantPageStoredFormula)?.latex
}

public enum InstantPageMathMode {
    case inline
    case block
}

public struct InstantPageMathRenderResult {
    public let image: LoomImage
    public let size: CGSize
    public let ascent: CGFloat
    public let descent: CGFloat
    public init(image: LoomImage, size: CGSize, width _: CGFloat, ascent: CGFloat, descent: CGFloat) {
        self.image = image
        self.size = size
        self.ascent = ascent
        self.descent = descent
    }
}

public final class InstantPageMathAttachment {
    public let rendered: InstantPageMathRenderResult

    public init(rendered: InstantPageMathRenderResult) {
        self.rendered = rendered
    }
}

func instantPageMathAttachment(latex: String, fontSize: CGFloat, textColor: PlatformColor, mode: InstantPageMathMode) -> InstantPageMathAttachment? {
    return makeInstantPageMathAttachment(latex: latex, fontSize: fontSize, textColor: textColor, mode: mode, authoring: false)
}

public func instantPageMathAttachmentForAuthoring(latex: String, fontSize: CGFloat, textColor: PlatformColor, mode: InstantPageMathMode) -> InstantPageMathAttachment? {
    return makeInstantPageMathAttachment(latex: latex, fontSize: fontSize, textColor: textColor, mode: mode, authoring: true)
}

public func instantPageMathImageForAuthoring(latex: String, fontSize: CGFloat, color: LoomColor, mode: InstantPageMathMode) -> LoomPixelImage? {
    let textColor = PlatformColor(color)
    return instantPageMathAttachmentForAuthoring(latex: latex, fontSize: fontSize, textColor: textColor, mode: mode)?.rendered.image.cgImage
}

private func makeInstantPageMathAttachment(latex: String, fontSize: CGFloat, textColor: PlatformColor, mode: InstantPageMathMode, authoring: Bool) -> InstantPageMathAttachment? {
    let multiplier: CGFloat = 1.12
    let effectiveFontSize = fontSize * multiplier
    guard let rendered = InstantPageRenderHooks.shared.renderMath(latex, effectiveFontSize, textColor, mode, authoring) else {
        return nil
    }
    return InstantPageMathAttachment(rendered: rendered)
}
