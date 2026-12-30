import Foundation
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme

final class GallerySponsoredButton: GalleryBadge {
    init?(context: any AccountContextProtocol) {
        super.init(context: context, id: "gallery.sponsored-button", event: "activate", size: CGSize(width: 300, height: 40),
                   automaticallyUpdatesAppearance: false, rendersInitially: false)
    }

    func update(title: String) {
        screen.view.theme.colors["sponsoredButtonFill"] = darkAppearance.colors.grayBackground.cgColor
        screen.view.set("content", .record(["title": .string(title)]))
        screen.view.updateNow()
    }
}
