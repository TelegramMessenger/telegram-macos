import Foundation
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme

struct GalleryChrome {
    let backdrop: LoomLayerHost?
    let fields: LoomRecord

    init(tokens: Value = LoomSkinHost.chatTokens, size: CGSize = .zero, scale: CGFloat = 1) {
        let id = "gallery.chrome"
        backdrop = LoomArtwork.document(id, bundle: .module).map {
            LoomArtwork.host(id, document: $0, state: [:], size: size, scale: scale, rendersInitially: false)
        }
        backdrop?.handle("measure", [tokens])
        backdrop?.updateNow()
        if case let .record(result)? = backdrop?.value(of: "chrome") { fields = result } else { fields = [:] }
    }

    func install(in pager: LoomPlatformView) {
        guard let backdrop else { return }
        let place = LoomLayerSlot(flipped: false).view
        place.frame = pager.bounds
        place.autoresizingMask = [.width, .height]
        place.layer?.addSublayer(backdrop.layer)
        pager.addSubview(place, positioned: .below, relativeTo: nil)
    }

    var height: CGFloat { CGFloat(fields["height"]?.asFiniteDouble ?? 0) }
    var bottom: CGFloat { CGFloat(fields["bottom"]?.asFiniteDouble ?? 0) }
    var alpha: CGFloat { CGFloat(fields["alpha"]?.asFiniteDouble ?? 0) }
}
