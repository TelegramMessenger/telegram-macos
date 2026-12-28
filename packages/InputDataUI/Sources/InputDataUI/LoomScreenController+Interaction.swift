import Foundation
import Colors
import LoomUI

final class LoomInteractionContent: InteractionContentViewProtocol {
    private weak var controller: LoomScreenController?
    private let map: (AnyHashable) -> String?

    init(controller: LoomScreenController, map: @escaping (AnyHashable) -> String?) {
        (self.controller, self.map) = (controller, map)
    }

    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? {
        guard let id = map(stableId), let view = controller?.loomView, let proxy = view.interactionView(id: id) else { return nil }
        return InteractionContentAnchor(view: proxy)
    }

    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {}
}

public extension LoomScreenController {
    func interactionContent(map: @escaping (AnyHashable) -> String?) -> InteractionContentViewProtocol {
        LoomInteractionContent(controller: self, map: map)
    }
}
