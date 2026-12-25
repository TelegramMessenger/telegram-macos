import CallVideoCore
import Foundation
import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices

extension CallWindowTransition: LoomWindowFlight {
    public static let document = try? LoomScreenSource.bundled(id: "call.window.transition", bundle: .module).bundledDocument()

    public static var windowCornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return 16
        } else {
            return 10
        }
    }

    public static func fits(_ size: CGSize) -> Bool { CallWindowGeometry.fits(size) }

    public static func local(_ rect: CGRect, in screen: CGRect) -> [Double] { CallWindowGeometry.local(rect, in: screen) }

    public static func hex(_ color: PlatformColor) -> String {
        let rgb = color.sRGB
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent].map { Int((max(0, min(1, $0)) * 255).rounded()) }
        return "#" + components.map { String(format: "%02x", $0) }.joined()
    }
}

public protocol PeerCallWindow: CallWindow {
    var minSize: CGSize { get set }
    func comeForward()
    func mount(_ content: LoomHost)
    func observeResize(_ changed: @escaping () -> Void) -> PlatformObservation
    func open(_ content: LoomHost, source: WindowSource?, attach: @escaping () -> Void, completion: @escaping () -> Void) -> CallWindowTransition?
    func fold(_ content: LoomHost, source: WindowSource?, completion: @escaping () -> Void)
}
