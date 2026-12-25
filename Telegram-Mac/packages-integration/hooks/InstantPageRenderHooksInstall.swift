import AppKit; import SwiftMath
import AppWiring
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
    InstantPageRenderHooks.install(instantPageRenderHooks { LoomImage($0.image(color: $1.nsColor)) })
}
