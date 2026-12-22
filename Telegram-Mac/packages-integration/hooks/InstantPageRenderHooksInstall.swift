import AppKit; import SwiftMath
import InstantPageRendering
import RichTextEditorViews; import LoomUI

private extension MTMathRenderedFormula {
    var image: NSImage { NSImage(size: size, flipped: false) { _ in NSGraphicsContext.current.map { display.draw($0.cgContext) } != nil } }
}

func installInstantPageRenderHooks() {
    RichTextFormulaRenderer.render = { latex, fontSize, textColor in
        guard let rendered = MTMathRenderer.render(latex: latex, fontSize: fontSize, textColor: textColor.cgColor, mode: .text) else {
            return nil
        }
        return RichTextFormulaRenderResult(image: rendered.image, size: rendered.size, descent: rendered.descent)
    }
    InstantPageRenderHooks.install(InstantPageRenderHooks(renderMath: { latex, fontSize, textColor, mode, authoring in
        let renderMode: MTMathUILabelMode = mode == .inline ? .text : .display
        let rendered = authoring ? MTMathRenderer.renderForAuthoring(latex: latex, fontSize: fontSize, textColor: textColor.cgColor, mode: renderMode) : MTMathRenderer.render(latex: latex, fontSize: fontSize, textColor: textColor.cgColor, mode: renderMode)
        guard let rendered else {
            return nil
        }
        return InstantPageMathRenderResult(image: LoomImage(rendered.image), size: rendered.size, width: rendered.width, ascent: rendered.ascent, descent: rendered.descent)
    }))
}
