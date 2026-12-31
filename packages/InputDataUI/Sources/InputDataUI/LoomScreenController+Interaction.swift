import Foundation
import LoomUI

final class LoomInteractionContent: InteractionContentViewProtocol {
    private weak var controller: LoomScreenController?
    private let map: (AnyHashable) -> String?

    init(controller: LoomScreenController, map: @escaping (AnyHashable) -> String?) {
        (self.controller, self.map) = (controller, map)
    }

    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? {
        guard let id = map(stableId), let view = controller?.platformView else { return nil }
        if let view = view as? LoomView { return view.interactionView(id: id).map(InteractionContentAnchor.init(view:)) }
        guard let location = view.popoverLocation(id) else { return nil }
        return InteractionContentAnchor { [weak view] in view.flatMap { host in location().map { .init(view: host, rect: $0) } } }
    }

    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {}
}

public extension LoomScreenController {
    func interactionContent(map: @escaping (AnyHashable) -> String?) -> InteractionContentViewProtocol {
        LoomInteractionContent(controller: self, map: map)
    }
}
