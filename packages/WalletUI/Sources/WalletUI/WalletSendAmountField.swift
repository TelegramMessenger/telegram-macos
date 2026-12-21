import Cocoa
import Metal
import MetalEngine
import LoomAppKit; import FoundationUtils
import TelegramTheme
import LoomCore
import LoomUI
import SceneEffects

@available(macOS 10.15, *)
final class WalletSendDiamondControl: LoomNativePlaybackControl, LoomNativeAnimatedControl {
    private var diamondWidth: CGFloat = 0
    private var openingScale: CGFloat = 1
    private var stillSide: CGFloat = 0

    #if arch(arm64)
    private let diamondView = InteractiveDiamondView(frame: .zero)
    private var released = false
    private var liveDiamond: InteractiveDiamondView? { released ? nil : diamondView }
    private var refractionMask: (mask: LoomGlyphMask, texture: MTLTexture)?
    #else
    private let iconView = LottiePlayerView(frame: .zero)
    private var didStartAnimation = false
    #endif
    private var visible = false
    private var playable = false
    private var shown = true
    private var switching = false
    private var expanded = false
    private var slot = CGRect.zero
    private var opening = false
    private var opened = false
    var onExpanded: () -> Void = {}

    init() {
        view.setAccessibilityElement(false)
        #if arch(arm64)
        diamondView.onExpansionChanged = { [weak self] expanded in
            guard let self else { return }
            self.expanded = expanded
            self.applyDepth()
            if expanded { self.onExpanded() }
        }
        #else
        iconView.isEventLess = true
        #endif
    }

    var view: NSView {
        #if arch(arm64)
        return diamondView.slot.view
        #else
        return iconView
        #endif
    }
    var followsAncestorOpacity: Bool { true }
    var followsAncestorMotion: Bool { true }
    var playsInBackgroundWindow: Bool { true }

    func setPlayable(_ playable: Bool) {
        guard self.playable != playable else { return }
        self.playable = playable
        apply()
    }

    func frame(for rect: CGRect) -> CGRect {
        let resized = slot.size != rect.size
        slot = rect
        if resized { apply() }
        return slot
    }

    private func applyDepth() {
        #if arch(arm64)
        liveDiamond?.slot.view.layer?.zPosition = expanded || opening ? 1 : 0
        #else
        iconView.layer?.zPosition = opening ? 1 : 0
        #endif
    }

    func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        visible = true
        shown = element.style.value > 0
        if shown { switching = false }
        if case let .record(playback) = element.style.playback {
            diamondWidth = CGFloat(playback["width"]?.asDouble ?? 0)
            openingScale = CGFloat(playback["openingScale"]?.asDouble ?? 1)
            stillSide = CGFloat(playback["still"]?.asDouble ?? 0)
            setOpening(playback["opening"]?.isTruthy == true && !opened)
        }
        apply()
    }

    func apply(_ values: [String: Double]) {
        guard opening, let scale = values["scale"] else { return }
        #if arch(arm64)
        liveDiamond?.updateOpeningScale(CGFloat(scale))
        #endif
    }

    func handle(event name: String, arguments: [Value]) {
        if name == "settled" {
            opened = true
            setOpening(false)
        }
    }

    private func setOpening(_ value: Bool) {
        guard opening != value else { return }
        opening = value
        applyDepth()
        #if arch(arm64)
        liveDiamond?.updateOpeningScale(value ? openingScale : nil)
        #endif
    }

    private var rendering: Bool { visible && playable && (shown || switching) }

    func spin(velocity: Double, decay: Double = 0.7) {
        guard visible, playable else { return }
        if !rendering {
            switching = true
            apply()
        }
        #if arch(arm64)
        liveDiamond?.spin(Float(velocity), decay: Float(decay))
        #endif
    }

    private func apply() {
        #if arch(arm64)
        guard let diamondView = liveDiamond, slot.width > 0, diamondWidth > 0 else { return }
        diamondView.update(size: slot.size, diamondWidth: diamondWidth, isVisible: rendering, lightBackground: !theme.colors.isDark, metricsScale: diamondWidth / 34)
        diamondView.isInteractionEnabled = rendering && shown
        #else
        if rendering, !didStartAnimation, let url = Bundle.main.url(forResource: "wallet_diamond", withExtension: "tgs"), let data = try? Data(contentsOf: url) {
            didStartAnimation = true
            iconView.set(LottieAnimation(compressed: data, key: .init(key: .bundle("wallet_diamond"), size: NSMakeSize(stillSide, stillSide)), cachePurpose: .none, playPolicy: .onceEnd, maximumFps: 60))
        } else if !rendering {
            iconView.set(nil)
            didStartAnimation = false
        }
        #endif
    }

    #if arch(arm64)

    func refract(_ value: Value?) {
        guard let diamondView = liveDiamond else { return }
        guard case let .record(fields)? = value, let digit = fields["digit"]?.asString, !digit.isEmpty else {
            diamondView.updateRefractionSource(nil)
            return
        }
        let scale = diamondView.slot.view.window?.backingScaleFactor ?? 2
        guard let mask = LoomGlyphMask.make(digit, font: fields["font"] ?? .double(34), scale: scale) else {
            refractionMask = nil
            diamondView.updateRefractionSource(nil)
            return
        }
        if refractionMask?.mask != mask {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: mask.width, height: mask.height, mipmapped: false)
            descriptor.usage = .shaderRead
            guard let texture = MetalEngine.shared.device.makeTexture(descriptor: descriptor) else {
                refractionMask = nil
                diamondView.updateRefractionSource(nil)
                return
            }
            texture.replace(region: MTLRegionMake2D(0, 0, mask.width, mask.height), mipmapLevel: 0, withBytes: mask.bytes, bytesPerRow: mask.width)
            refractionMask = (mask, texture)
        }
        guard let texture = refractionMask?.texture else { return }
        let dx = CGFloat(fields["dx"]?.asDouble ?? 0)
        let dy = CGFloat(fields["dy"]?.asDouble ?? 0)
        diamondView.updateRefractionSource(InteractiveDiamondView.RefractionSource(texture: texture, uv: SIMD4(0, 0, 1, 1), rect: mask.rect.offsetBy(dx: dx, dy: dy)))
    }

    func takeTransferDiamond() -> WalletSendTransferAnimationSource? {
        guard visible, let diamond = liveDiamond,
              let source = WalletSendTransferAnimationSource.capture(diamond: diamond, width: diamondWidth) else {
            return nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        released = true
        refractionMask = nil
        diamond.prepareForWalletTransfer()
        return source
    }
    #endif
}
