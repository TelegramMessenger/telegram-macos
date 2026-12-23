import Foundation
import FoundationUtils; import Colors
import LoomUI

final class LoomInteractionContent: InteractionContentViewProtocol {
    private weak var controller: LoomScreenController?
    private let map: (AnyHashable) -> String?
    private let hidesElement: Bool
    private var hidden: Set<String> = []

    init(controller: LoomScreenController, hidesElement: Bool, map: @escaping (AnyHashable) -> String?) {
        (self.controller, self.hidesElement, self.map) = (controller, hidesElement, map)
    }

    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? {
        guard let id = map(stableId), let view = controller?.loomView, let proxy = view.interactionView(id: id) else { return nil }
        if hidesElement {
            for other in hidden where other != id { view.setInteractionHidden(false, id: other) }
            hidden = [id]
            view.setInteractionHidden(true, id: id)
        }
        return InteractionContentAnchor(view: proxy)
    }

    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {
        if let view = controller?.loomView { hidden.forEach { view.setInteractionHidden(false, id: $0) } }
        hidden = []
    }

    deinit {
        if !hidden.isEmpty, let view = controller?.loomView { hidden.forEach { view.setInteractionHidden(false, id: $0) } }
    }
}

public extension LoomScreenController {
    func interactionContent(hidesElement: Bool = false, map: @escaping (AnyHashable) -> String?) -> InteractionContentViewProtocol {
        LoomInteractionContent(controller: self, hidesElement: hidesElement, map: map)
    }
}
