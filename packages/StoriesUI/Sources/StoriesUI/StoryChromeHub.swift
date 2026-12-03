import AppKit
import InlineStickerLayer
import LoomCore
import LoomUI
import TGUIKit

final class StoryChromeHostedLayer: LoomHostedLayer {
    typealias Make = (CGSize, NSView?) -> CALayer?

    let layer = CALayer()
    private let make: Make
    private weak var host: NSView?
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

final class StoryChromeCounterControl: LoomNativeControl {
    private let container = View(frame: .zero)
    private let label = StoryAnimatedCountLabel(frame: .zero)
    private weak var hub: StoryChromeHub?
    private var applied: StoryChromeCounter?

    init(hub: StoryChromeHub) {
        self.hub = hub
        container.isEventLess = true
        container.layer?.masksToBounds = false
        label.isEventLess = true
        container.addSubview(label)
    }

    var view: NSView {
        container
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard let state = hub?.counters[element.style.image], state != applied else { return }
        let isNew = applied == nil
        applied = state
        let size = label.update(state.count, font: .digitalRound(state.fontSize), color: state.dark ? NSColor.white : NSColor.black, animated: animated && !isNew)
        label.change(size: size, animated: animated && !isNew)
        if isNew, animated {
            label.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            label.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.2)
        }
        let origin = CGPoint(x: state.size.width * 0.5 - size.width * 0.5, y: floorToScreenPixels(container.backingScaleFactor, state.size.height * 0.765 - 5))
        label.setFrameOrigin(origin)
        applyRotation(state)
    }

    private func applyRotation(_ state: StoryChromeCounter) {
        guard let layer = container.layer else { return }
        let angle = CGFloat(state.rotation * Double.pi / 180.0)
        let anchor = CGPoint(x: layer.anchorPoint.x * state.size.width, y: layer.anchorPoint.y * state.size.height)
        let center = CGPoint(x: state.size.width / 2, y: state.size.height / 2)
        let delta = CGPoint(x: center.x - anchor.x, y: center.y - anchor.y)
        let rotated = CGPoint(x: delta.x * cos(angle) - delta.y * sin(angle), y: delta.x * sin(angle) + delta.y * cos(angle))
        let rotation = CATransform3DMakeRotation(angle, 0, 0, 1)
        layer.sublayerTransform = CATransform3DConcat(rotation, CATransform3DMakeTranslation(delta.x - rotated.x, delta.y - rotated.y, 0))
    }
}

struct StoryChromeCounter: Equatable {
    let count: Int
    let fontSize: CGFloat
    let dark: Bool
    let rotation: Double
    let size: CGSize
}

final class StoryChromeHub {
    private struct WeakLayer {
        weak var value: StoryChromeHostedLayer?
    }

    var layerMakers: [String: StoryChromeHostedLayer.Make] = [:]
    var counters: [String: StoryChromeCounter] = [:]
    var caption: (() -> LoomNativeControl?)?
    private var layers: [String: WeakLayer] = [:]

    func hostedLayer(for element: Element) -> LoomHostedLayer? {
        let name = element.style.image
        guard let make = layerMakers[name] else { return nil }
        layers = layers.filter { $0.value.value != nil }
        let layer = StoryChromeHostedLayer(make: make)
        layers[name] = WeakLayer(value: layer)
        return layer
    }

    func control(for element: Element) -> LoomNativeControl? {
        let name = element.style.image
        if name == StoryChromeImages.captionMedia {
            return caption?()
        }
        if name.hasPrefix(StoryChromeImages.counterPrefix) {
            return StoryChromeCounterControl(hub: self)
        }
        return nil
    }

    func replay(_ name: String) {
        layers[name]?.value?.replay()
    }
}
