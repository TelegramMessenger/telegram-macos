import Foundation
import LoomCore
@_spi(LoomTools) import LoomUI

extension LoomPageView {
    func agentProbe(element: String?, question: String?, tokens: Int) -> [Value] {
        inspectionValues(agentTree(limit: 400, details: true, element: element, question: question, tokens: tokens))
    }
}
