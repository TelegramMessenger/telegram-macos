import AppKit
import InlineStickerLayer
import LoomCore
import LoomUI
import PlatformServices
final class StoryChromeHostedLayer: LoomHostedLayer {
    typealias Make = (CGSize, PlatformHost?) -> CALayer?

    let layer = CALayer()
    private let make: Make
    private weak var host: PlatformHost?
    private var current: CALayer?
    private var size: CGSize = .zero

    init(make: @escaping Make) {
        self.make = make
    }

    var playsMedia: Bool {
        true
    }

    func hosted(in view: NSView?) {
        host = view
        (current as? InlineStickerItemLayer)?.superview = view
    }

    func setPlayable(_ playable: Bool) {
        (current as? InlineStickerItemLayer)?.isPlayable = playable
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
        current?.removeFromSuperlayer()
        current = nil
        guard let made = make(size, host) else { return }
        made.frame = CGRect(origin: .zero, size: size)
        layer.addSublayer(made)
        current = made
    }

    func replay() {
        guard let sticker = current as? InlineStickerItemLayer else { return }
        sticker.isPlayable = true
        sticker.playAgain()
    }
}

final class StoryChromeHub {
    private struct WeakLayer {
        weak var value: StoryChromeHostedLayer?
    }

    var layerMakers: [String: StoryChromeHostedLayer.Make] = [:]
    private var layers: [String: WeakLayer] = [:]

    func hostedLayer(for element: Element) -> LoomHostedLayer? {
        let name = element.style.image
        guard let make = layerMakers[name] else { return nil }
        layers = layers.filter { $0.value.value != nil }
        let layer = StoryChromeHostedLayer(make: make)
        layers[name] = WeakLayer(value: layer)
        return layer
    }

    func replay(_ name: String) {
        layers[name]?.value?.replay()
    }
}
