import Foundation; import InputDataUI
import LoomApp; import LoomUI

final class SidebarFolderDropArtwork {
    let selected: Bool, images: [(LoomPixelImage?, LoomPixelImage?, LoomPixelImage?)]
    init?(id: String, screen: LoomScreenController, snapshots: () -> [LoomPixelImage?]) {
        guard case let .record(model)? = screen.slotValue("m") else { return nil }
        let contents = snapshots()
        guard contents.count == 3, let icon = contents[0], let title = contents[2] else { return nil }
        let pictures = screen.previewPictures("previewFolder", [.string(id)], elements: ["folder.icon.idle", "folder.icon.hover", "folder.icon.accent", "folder.title.idle", "folder.title.accent", "drop.selected"], scale: CGFloat(model["scale"]?.asFiniteDouble ?? 1))
        guard let idle = pictures["folder.icon.idle"], let hover = pictures["folder.icon.hover"],
              let accent = pictures["folder.icon.accent"], let normal = pictures["folder.title.idle"],
              let highlighted = pictures["folder.title.accent"] else { return nil }
        selected = pictures["drop.selected"] != nil
        let badge = contents[1], text = selected ? normal : title
        images = [(idle, selected ? icon : accent, hover), (badge, badge, badge), (text, selected ? title : highlighted, text)]
    }
}
