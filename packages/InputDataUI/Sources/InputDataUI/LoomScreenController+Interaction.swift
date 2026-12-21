import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
import LoomUI

final class LoomInteractionContent: InteractionContentViewProtocol {
    private weak var controller: LoomScreenController?
    private let map: (AnyHashable) -> String?
    private let hidesElement: Bool
    private var hidden: Set<String> = []

    init(controller: LoomScreenController, hidesElement: Bool, map: @escaping (AnyHashable) -> String?) {
        (self.controller, self.hidesElement, self.map) = (controller, hidesElement, map)
    }

    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        guard let id = map(stableId), let view = controller?.loomView, let proxy = view.interactionView(id: id) else { return nil }
        if hidesElement {
            for other in hidden where other != id { view.setInteractionHidden(false, id: other) }
            hidden = [id]
            view.setInteractionHidden(true, id: id)
        }
        return proxy
    }

    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {
        if let view = controller?.loomView { hidden.forEach { view.setInteractionHidden(false, id: $0) } }
        hidden = []
    }

    public func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {}

    deinit {
        if !hidden.isEmpty, let view = controller?.loomView { hidden.forEach { view.setInteractionHidden(false, id: $0) } }
    }
}

public extension LoomScreenController {
    func interactionContent(hidesElement: Bool = false, map: @escaping (AnyHashable) -> String?) -> InteractionContentViewProtocol {
        LoomInteractionContent(controller: self, hidesElement: hidesElement, map: map)
    }
}
