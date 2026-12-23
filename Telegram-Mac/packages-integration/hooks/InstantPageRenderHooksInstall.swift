import AppKit; import SwiftMath
import InstantPageRendering
import PlatformFormulaMac; import PlatformMac
import RichTextEditorViews; import LoomUI

func installInstantPageRenderHooks() {
    RichTextFormulaRenderer.render = { latex, fontSize, textColor in
        guard let rendered = MTMathRenderer.render(latex: latex, fontSize: fontSize, mode: .text) else {
            return nil
        }
        return RichTextFormulaRenderResult(image: rendered.drawing.image(color: textColor.nsColor), size: rendered.size, descent: rendered.descent)
    }
    InstantPageRenderHooks.install(InstantPageRenderHooks(renderMath: { latex, fontSize, textColor, mode, authoring in
        let renderMode: MTMathUILabelMode = mode == .inline ? .text : .display
        let rendered = authoring ? MTMathRenderer.renderForAuthoring(latex: latex, fontSize: fontSize, mode: renderMode) : MTMathRenderer.render(latex: latex, fontSize: fontSize, mode: renderMode)
        guard let rendered else {
            return nil
        }
        return InstantPageMathRenderResult(image: LoomImage(rendered.drawing.image(color: textColor.nsColor)), size: rendered.size, width: rendered.width, ascent: rendered.ascent, descent: rendered.descent)
    }))
}
