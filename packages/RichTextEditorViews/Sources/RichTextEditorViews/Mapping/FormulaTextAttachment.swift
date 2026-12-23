import Foundation
import PlatformServices

public struct RichTextFormulaRenderResult {
    public let image: AnyObject
    public let size: CGSize
    public let descent: CGFloat

    public init(image: AnyObject, size: CGSize, descent: CGFloat) {
        self.image = image
        self.size = size
        self.descent = descent
    }
}

public enum RichTextFormulaRenderer {
    public static var render: ((String, CGFloat, PlatformColor) -> RichTextFormulaRenderResult?)?
}

@available(macOS 12, *)
final class FormulaTextAttachment: PlatformTextAttachment {
    private let rendered: RichTextFormulaRenderResult
    var attachmentImage: AnyObject? { rendered.image }

    init?(latex: String, fontSize: CGFloat, color: PlatformColor) {
        guard !latex.isEmpty, let rendered = RichTextFormulaRenderer.render?(latex, fontSize, color) else { return nil }
        self.rendered = rendered
    }

    func attachmentBounds(for _: [NSAttributedString.Key: Any]) -> CGRect {
        CGRect(x: 0, y: -rendered.descent, width: rendered.size.width, height: rendered.size.height)
    }
}
