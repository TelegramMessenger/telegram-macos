#if canImport(CoreGraphics)
import CoreGraphics
#endif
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
        screen.view.theme.colors["sponsoredButtonFill"] = TelegramThemeHooks.shared.darkAppearance().colors.grayBackground.cgColor
        let size = title.isEmpty ? nil : LoomCoreTextBackend.Label(title, font: theme.fonts.medium(13)).layout(width: .greatestFiniteMagnitude, lineLimit: 1)?.size
        let spans: [Value] = size == nil ? [] : [.record(["text": .string(title), "size": .double(13), "weight": .string("medium"), "color": .string("#ffffff")])]
        screen.view.runtime.set("content", .record([
            "title": .string(title),
            "spans": .list(spans),
            "width": .double(Double(size?.width ?? 0)),
            "height": .double(Double(size?.height ?? 0)),
        ]))
        screen.view.updateNow()
    }
}
