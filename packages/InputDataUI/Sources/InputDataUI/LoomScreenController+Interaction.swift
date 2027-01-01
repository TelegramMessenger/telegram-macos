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
        guard let location = view.popoverLocation(id) else { return nil }
        return InteractionContentAnchor { [weak view] in view.flatMap { host in location().map { .init(view: host, rect: $0) } } }
    }

    func interactionControllerDidFinishAnimation(interactive _: Bool, for stableId: AnyHashable) {}
}

public extension LoomScreenController {
    func previewPictures(_ handler: String, _ arguments: [Value], state: [String: Value], elements: [String], scale: CGFloat) -> [String: LoomPixelImage] {
        guard let view = platformView, let document = view.pageDocument else { return [:] }
        let page = LoomApplicationPage(id: screenSource.id, document: document, context: viewContext(environment.currentContext), initialState: state, frame: view.bounds, images: view.images, trust: trust)
        page.platformView.backgroundToken = view.backgroundToken
        _ = page.handle(handler, arguments)
        page.platformView.updateNow()
        return Dictionary(elements.compactMap { id in page.platformView.snapshot(id: id, scale: scale).map { (id, $0) } }) { $1 }
    }

    func interactionContent(map: @escaping (AnyHashable) -> String?) -> InteractionContentViewProtocol {
        LoomInteractionContent(controller: self, map: map)
    }
}
