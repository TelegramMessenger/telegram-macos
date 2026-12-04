import Cocoa
import LoomNative
import AVFoundation
import LoomUI

public final class LoomInteractionContent: InteractionContentViewProtocol {
    private weak var controller: LoomScreenController?
    private let map: (AnyHashable) -> String?
    private let hidesElement: Bool
    private var hidden: Set<String> = []

    init(controller: LoomScreenController, hidesElement: Bool, map: @escaping (AnyHashable) -> String?) {
        self.controller = controller
        self.hidesElement = hidesElement
        self.map = map
    }

    public func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        guard let id = map(stableId), let view = controller?.loomView else { return nil }
        let proxy = view.interactionView(id: id)
        if hidesElement, proxy != nil {
            for other in hidden where other != id { view.setInteractionHidden(false, id: other) }
            hidden = [id]
            view.setInteractionHidden(true, id: id)
        }
        return proxy
    }

    public func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable) {
        guard let view = controller?.loomView else { return }
        for id in hidden { view.setInteractionHidden(false, id: id) }
        hidden = []
    }

    public func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {
    }

    public func videoTimebase(for stableId: AnyHashable) -> CMTimebase? {
        nil
    }

    public func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?) {
    }

    deinit {
        let hidden = self.hidden
        guard !hidden.isEmpty, let view = controller?.loomView else { return }
        for id in hidden { view.setInteractionHidden(false, id: id) }
    }
}

public extension LoomScreenController {
    func interactionContent(hidesElement: Bool = false, map: @escaping (AnyHashable) -> String?) -> InteractionContentViewProtocol {
        LoomInteractionContent(controller: self, hidesElement: hidesElement, map: map)
    }
}
