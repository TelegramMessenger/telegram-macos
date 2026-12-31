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
        screen?.platformView.allowsHitTest = { _ in false }
    }

    private(set) var hexStops: [String] = []

    var gradient: [PlatformColor] = [] {
        didSet {
            screen?.handle("gradient", [.list(gradient.map(PeerInfoHeaderInk.rgba))])
            hexStops = screen?.view.value(of: "colors")?.asList?.compactMap(\.asString) ?? []
        }
    }

    func profileGradientColor(at y: CGFloat, sample: String = "sampleColor") -> PlatformColor {
        guard let screen, screen.handle(sample, [.double(y)]),
              let value = screen.view.value(of: "sample"), let color = LoomColorComponents.materialColor(value) else { return .clear }
        if sample == "sampleCard", case .record = value {
            screen.handle("cardMaterial", [PeerInfoHeaderInk.rgba(color)])
            return LoomColorComponents.materialColor(screen.view.value(of: "sample")) ?? .clear
        }
        return color
    }
}
