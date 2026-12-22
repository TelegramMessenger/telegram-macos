import Foundation
import LoomCore
import LoomUI

final class SidebarFolderDropArtwork {
    let selected: Bool, images: [(LoomPixelImage?, LoomPixelImage?, LoomPixelImage?)]
    init?(id: String, view: LoomView, snapshots: () -> [LoomPixelImage?]) {
        guard case let .record(model)? = view.runtime.value(of: "m"), let row = model["rows"]?.asList?.first(where: { value in
                  guard case let .record(fields) = value else { return false }
                  return "folder." + (fields["id"]?.text ?? "") == id
              }), case let .record(fields) = row else { return nil }
        let contents = snapshots()
        guard contents.count == 3, let icon = contents[0], let title = contents[2] else { return nil }
        let preview = LoomView(document: view.runtime.document, theme: view.theme, environment: view.runtime.environment,
                               initialState: ["m": .record(model), "preview": row, "pw": .double(view.bounds.width)],
                               frame: view.bounds, images: view.images, trust: view.runtime.trust, startsSources: false)
        preview.backgroundToken = view.backgroundToken
        preview.updateNow()
        let scale = CGFloat(model["scale"]?.asFiniteDouble ?? 1)
        func capture(_ name: String) -> LoomPixelImage? { preview.renderedImage(ofElement: name, scale: scale)?.image }
        guard let idle = capture("folder.icon.idle"), let hover = capture("folder.icon.hover"),
              let accent = capture("folder.icon.accent"), let normal = capture("folder.title.idle"),
              let highlighted = capture("folder.title.accent") else { return nil }
        selected = fields["id"]?.text == model["selectedId"]?.text
        let badge = contents[1], text = selected ? normal : title
        images = [(idle, selected ? icon : accent, hover), (badge, badge, badge), (text, selected ? title : highlighted, text)]
    }
}
