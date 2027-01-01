import Foundation
import LoomApp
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
    func previewPictures(_ handler: String, _ arguments: [Value], state: [String: Value], elements: [String], scale: CGFloat) -> [String: LoomPixelImage] {
        guard let view = platformView, let document = view.pageDocument else { return [:] }
        let copy = LoomView(document: document, theme: view.theme, environment: view.pageEnvironment, initialState: state, frame: view.bounds, images: view.images, trust: trust, startsSources: false, rendersInitially: false)
        copy.backgroundToken = view.backgroundToken
        _ = copy.handle(handler, arguments)
        return Dictionary(elements.compactMap { id in copy.renderedImage(ofElement: id, scale: scale).map { (id, $0.image) } }) { $1 }
    }

    func interactionContent(map: @escaping (AnyHashable) -> String?) -> InteractionContentViewProtocol {
        LoomInteractionContent(controller: self, map: map)
    }
}
