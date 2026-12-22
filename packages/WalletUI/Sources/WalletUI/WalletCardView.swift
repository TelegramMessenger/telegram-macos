import LoomAppKit
import Metal
import MetalEngine
import SceneEffects

func walletDiamondRefractionTexture(_ image: PlatformImage) -> MTLTexture? {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: image.width, height: image.height, mipmapped: false)
    descriptor.usage = .shaderRead
    guard let pixels = image.pixels, let texture = MetalEngine.shared.device.makeTexture(descriptor: descriptor) else { return nil }
    texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0, withBytes: [UInt8](pixels.premultipliedRGBA), bytesPerRow: image.width * 4)
    return texture
}

final class WalletCardDiamond: LoomNativeSnapshotControl {
    #if arch(arm64)
    static let isSupported = true
    #else
    static let isSupported = false
    #endif
    static let name = "wallet.card.diamond"

    private let diamond: InteractiveDiamondView
    private(set) lazy var view = diamond.slot.view
    private weak var card: LoomView?
    private var stopObserving: (() -> Void)?
    private var snapshot: LoomElementSnapshot?
    private var state = LoomRecord()

    init(_ diamond: InteractiveDiamondView, card: LoomView? = nil, expanded: ((Bool) -> Void)? = nil, changed: @escaping (Value) -> Void) {
        self.diamond = diamond
        self.card = card
        view.setAccessibilityElement(false)
        diamond.onExpansionChanged = { [weak self] in
            expanded?($0)
            self?.updateRefraction()
        }
        diamond.onMotionUpdated = { changed($0.map { .list([.double($0.rotation), .double($0.time), $0.transferEnergy.map { .double($0) } ?? .null]) } ?? .list([])) }
        stopObserving = card?.observePointer { [weak self] in self?.updateTilt() }
    }

    deinit { stopObserving?() }

    var followsAncestorOpacity: Bool { card == nil }
    var followsAncestorTransforms: Bool { card != nil }
    var drawsOutsideFrame: Bool { true }

    private func numbers(_ name: String) -> [Double] { state[name]?.asList?.compactMap(\.asDouble) ?? [] }
    private func number(_ name: String) -> Double { state[name]?.asDouble ?? 0 }
    private func flag(_ name: String) -> Bool { state[name]?.isTruthy == true }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard case let .record(next) = element.style.embedState, next != state else { return }
        let previous = state
        state = next
        let surface = numbers("card"), frame = numbers("frame"), tint = numbers("tint")
        if surface.count == 2, frame.count == 2 {
            diamond.starContainer = CGRect(x: -frame[0], y: -frame[1], width: surface[0], height: surface[1])
            view.isHidden = !flag("rendering")
        }
        diamond.update(size: CGSize(width: number("side"), height: number("side")), diamondWidth: number("width"), isVisible: flag("rendering"), lightBackground: false,
                       appearance: state["appearance"] == "cool" ? .cool : .white, expansionStyle: card == nil ? .downward : .wallet, tapToSpin: true)
        if diamond.isInteractionEnabled != flag("interactive") { diamond.isInteractionEnabled = flag("interactive") }
        diamond.setTint(tint.count == 4 ? PlatformColor(red: tint[0], green: tint[1], blue: tint[2], alpha: 1) : nil, amount: tint.last ?? 0)
        diamond.updateTransferState(isSending: flag("sending"), animateCompletion: flag("completes"))
        if let spin = previous["spin"], spin != state["spin"] { diamond.spin(Float(numbers("spin")[0]), decay: Float(number("decay"))) }
        if let push = previous["push"], push != state["push"] { diamond.pushFromBelow(strength: Float(numbers("push")[0])) }
        updateTilt()
    }

    func snapshotChanged(_ snapshot: LoomElementSnapshot?) {
        self.snapshot = snapshot
        if diamond.isExpanded { updateRefraction() }
    }

    private func updateTilt() {
        guard let card else { return }
        let limit = number("tilt")
        let pointer = limit > 0 ? card.pointerState(of: "face") ?? LoomPointerState() : LoomPointerState()
        diamond.updateWalletTilt(pitch: -pointer.y * limit, roll: pointer.x * limit + pointer.roll, scale: 1, leftInset: number("leftInset"))
    }

    private func updateRefraction() {
        guard diamond.isExpanded, let snapshot, let image = snapshot.image, let texture = walletDiamondRefractionTexture(PlatformImage(image)) else {
            return diamond.updateRefractionSource(nil)
        }
        let rect = snapshot.rect.offsetBy(dx: -view.bounds.midX, dy: -view.bounds.midY)
        diamond.updateRefractionSource(InteractiveDiamondView.RefractionSource(texture: texture, uv: SIMD4(0, 0, 1, 1), rect: rect, preservesColors: true))
    }
}
