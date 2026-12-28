import Colors
import Foundation
import InputDataUI
import LoomTelegram
import LoomUI

final class PeerInfoBackdrop {
    let screen: LoomEmbeddedScreen?

    init(frame: NSRect, environment: LoomUIEnvironment? = nil) {
        let environment = environment ?? LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        screen = LoomEmbeddedScreen(.bundled(id: "peerinfo.backdrop", bundle: .module), environment: environment, account: nil, frame: frame)
        screen?.view.hostHitTest = { _, _ in nil }
    }

    private(set) var hexStops: [String] = []

    var gradient: [PlatformColor] = [] {
        didSet {
            guard let view = screen?.view else { return }
            view.handle("gradient", [.list(gradient.map(PeerInfoHeaderInk.rgba))])
            hexStops = view.value(of: "colors")?.asList?.compactMap(\.asString) ?? []
        }
    }

    func profileGradientColor(at y: CGFloat, sample: String = "sampleColor") -> PlatformColor {
        guard let pageClient = screen?.view, pageClient.dispatch(sample, [.double(y)]),
              let value = pageClient.value(of: "sample"), let color = LoomColorComponents.materialColor(value) else { return .clear }
        if sample == "sampleCard", case .record = value {
            pageClient.dispatch("cardMaterial", [PeerInfoHeaderInk.rgba(color)])
            return LoomColorComponents.materialColor(pageClient.value(of: "sample")) ?? .clear
        }
        return color
    }
}
