import InstantPageCore; import LoomCore; import Colors; import Foundation; import LoomUI
import PlatformServices
import Postbox
import SwiftMath
#if canImport(MacPixels)
import MacPixels
#endif

protocol InstantPageStoredFormula: Media, InstantPageFormula {
    func attachment(fontSize: CGFloat, textColor: PlatformColor) -> InstantPageMathAttachment?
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
    let mode: MTMathUILabelMode = mode == .inline ? .text : .display, fontSize = fontSize * 1.12
    let formula = authoring ? MTMathRenderer.renderForAuthoring(latex: latex, fontSize: fontSize, mode: mode)
        : MTMathRenderer.render(latex: latex, fontSize: fontSize, mode: mode)
    guard let formula, let pixels = formula.drawing.raster(scale: System.backingScale, color: textColor.sRGB)?.cgImage else { return nil }
    return InstantPageMathAttachment(rendered: InstantPageMathRenderResult(image: LoomImage(pixels, size: formula.size), size: formula.size, width: formula.width,
                                                                           ascent: formula.ascent, descent: formula.descent))
}
