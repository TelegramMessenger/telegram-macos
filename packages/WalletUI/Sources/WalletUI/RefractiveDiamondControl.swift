import Foundation
import LoomAppKit
import PlatformServices
import LoomCore
import FoundationUtils
import LoomUI
import Metal
import MetalEngine
import SceneEffects

#if arch(arm64)
private final class RefractiveVisualLayer: LoomLayerProvider {
    let nativeContent: LoomHostLayer = SimpleLayer()
    let diamondContainer = SimpleLayer()

    init() {
        layer.addSublayer(diamondContainer)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}

final class RefractiveVisuals {
    fileprivate weak var layer: RefractiveVisualLayer?
    var media: LoomNativeControlFactory {
        { element, _ in element.style.image.hasPrefix("walletReceive:diamond:") ? WalletReceiveQrDiamondControl(visuals: self) : nil }
    }
    var layers: LoomHostedLayerFactory {
        { element in
            guard element.style.image.hasPrefix("walletReceive:qrVisuals:") else { return nil }
            let layer = RefractiveVisualLayer()
            self.layer = layer
            return layer
        }
    }
}

private final class WalletReceiveQrDiamondControl: LoomNativePlaybackControl, LoomNativeAnimatedControl, LoomNativeSnapshotControl, LoomHostProvider {
    private let visuals: RefractiveVisuals
    private let diamond = InteractiveDiamondView(frame: NSZeroRect)
    private weak var container: RefractiveVisualLayer?
    private var slot: CGRect = .zero
    private var cutout: CGRect = .zero
    private var diamondWidth: CGFloat = 0
    private var lift: CGFloat = 0
    private var introEnded = false
    private var lightBackground = false
    private var snapshot: LoomElementSnapshot?
    private var refractionTexture: MTLTexture?

    init(visuals: RefractiveVisuals) {
        self.visuals = visuals
        diamond.slot.view.layer?.masksToBounds = false
        diamond.onExpansionChanged = { [weak self] expanded in
            guard let self else {
                return
            }
            if expanded {
                self.endIntro()
            }
            self.updateRefraction()
        }
    }

    deinit {
        diamond.setRenderingContainer(nil)
    }

    var nativeHost: LoomHost { diamond.slot.view }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard case let .record(fields) = element.style.playback else {
            return
        }
        lightBackground = fields["lightBackground"]?.isTruthy == true
        cutout = CGRect(x: fields["x"]?.asDouble ?? 0, y: fields["y"]?.asDouble ?? 0, width: fields["side"]?.asDouble ?? 0, height: fields["side"]?.asDouble ?? 0)
        diamondWidth = CGFloat(fields["width"]?.asDouble ?? 0)
        render()
    }

    func frame(for rect: CGRect) -> CGRect {
        slot = rect
        render()
        return diamondFrame
    }

    func setPlayable(_ playable: Bool) {
        render()
    }

    func apply(_ values: [String: Double]) {
        guard !introEnded, let lift = values["lift"], let scale = values["scale"] else { return }
        self.lift = CGFloat(lift)
        diamond.updateOpeningScale(CGFloat(scale))
        position()
    }

    func handle(event name: String, arguments: [Value]) {
        if name == "settled" {
            endIntro()
        }
    }

    func snapshotChanged(_ snapshot: LoomElementSnapshot?) {
        self.snapshot = snapshot
        refractionTexture = nil
        updateRefraction()
    }

    private var diamondFrame: CGRect {
        cutout.offsetBy(dx: slot.minX, dy: slot.minY + lift)
    }

    private func render() {
        guard cutout.width > 0, slot.width > 0, slot.height > 0 else {
            diamond.isRenderingEnabled = false
            return
        }
        let inWindow = diamond.slot.view.window != nil
        if !inWindow {
            container = nil
            diamond.setRenderingContainer(nil)
        } else if container !== visuals.layer {
            container = visuals.layer
            diamond.setRenderingContainer(container?.diamondContainer)
        }
        position()
        diamond.update(size: cutout.size, diamondWidth: diamondWidth, isVisible: inWindow, lightBackground: lightBackground, animationMode: .continuous)
        updateRefraction()
    }

    private func position() {
        withoutLayerActions {
            let frame = diamondFrame
            if diamond.slot.view.frame != frame {
                diamond.slot.view.frame = frame
            }
            if let layer = container?.diamondContainer {
                let local = cutout.offsetBy(dx: 0, dy: lift)
                if layer.frame != local {
                    layer.frame = local
                }
            }
        }
    }

    private func endIntro() {
        guard !introEnded else { return }
        introEnded = true
        lift = 0
        diamond.updateOpeningScale(nil)
        position()
    }

    private func updateRefraction() {
        guard diamond.isExpanded, let snapshot, let image = snapshot.image else {
            diamond.updateRefractionSource(nil)
            return
        }
        if refractionTexture == nil {
            refractionTexture = walletDiamondRefractionTexture(PlatformImage(image))
        }
        guard let texture = refractionTexture else {
            diamond.updateRefractionSource(nil)
            return
        }
        let rect = snapshot.rect.offsetBy(dx: -cutout.midX, dy: -(cutout.midY + lift))
        diamond.updateRefractionSource(InteractiveDiamondView.RefractionSource(texture: texture, uv: SIMD4(0, 0, 1, 1), rect: rect, preservesColors: true))
    }
}
#endif
