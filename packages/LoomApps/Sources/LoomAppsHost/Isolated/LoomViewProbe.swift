import Foundation
import LoomCore
import LoomUI

extension LoomView {
    func agentProbe(element: String?, question: String?, tokens: Int) -> [Value] {
        let inspector = LoomElementInspector(
            runtime: runtime,
            bounds: bounds,
            activeElement: activeElement,
            drawnFrameInRoot: { self.rect(of: $0) },
            isInteractive: { $0.isInteractive },
            inspectionColor: { self.theme.color($0, default: "text").components },
            inspectionText: { style, _ in
                let font = self.theme.font(style.font)
                return ("\(font.fontName) \(font.pointSize)", nil, 0)
            }
        )
        return inspectionValues(inspector.inspectionTree(ElementInspectionQuery(limit: 400, details: true, element: element, question: question, tokens: tokens)))
    }

    func automationTap(_ element: Element) -> Bool {
        let frame = rect(of: element)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return bounds.contains(center) && click(at: center)
    }
}
