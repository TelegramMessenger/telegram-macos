import LoomApp; import LoomCore; import Colors; import Foundation; import LoomUI
import PlatformServices
import SwiftMath
#if canImport(MacPixels)
import MacPixels
#endif

public final class ArticleFormulaImages: LoomImageSource {
    private var images: [String: LoomImage] = [:]

    public init() {}

    public func add(_ formula: InstantPageMathAttachment) -> String {
        let image = formula.rendered.image
        let source = "articleFormula:\(image.identity)"
        images[source] = image
        return source
    }

    public func removeAll() { images.removeAll() }

    public func handles(_ name: String) -> Bool { name.hasPrefix("articleFormula:") || name.hasPrefix("articleAction.") }

    public func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        let icon = name.hasPrefix("articleAction.") ? InstantPageButtonUIIcon(rawValue: String(name.dropFirst("articleAction.".count))) : nil
        update(images[name]?.cgImage ?? instantPageButtonActionIcon(icon), false)
        return nil
    }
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
}

public final class InstantPageMathAttachment {
    public let rendered: InstantPageMathRenderResult

    public init(rendered: InstantPageMathRenderResult) {
        self.rendered = rendered
    }
}

public func instantPageMathAttachment(latex: String, fontSize: CGFloat, textColor: PlatformColor, mode: InstantPageMathMode) -> InstantPageMathAttachment? {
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
    let formula = MTMathRenderer.render(latex: latex, fontSize: fontSize, mode: mode, isAuthoring: authoring)
    guard let formula, let pixels = formula.drawing.raster(scale: System.backingScale, color: textColor.sRGB)?.cgImage else { return nil }
    return InstantPageMathAttachment(rendered: InstantPageMathRenderResult(image: LoomImage(pixels, size: formula.size), size: formula.size,
                                                                           ascent: formula.ascent, descent: formula.descent))
}
