import Cocoa
import TGUIKit
import ColorPalette
import TelegramTheme

public final class StarsButtonEffectLayer: SimpleLayer {
    fileprivate static let whiteParticle: CGImage = TelegramThemeHooks.shared.image(.starReactionParticle).precomposed(.white)

    public let emitterLayer = CAEmitterLayer()

    private var currentColor: CGColor?
    private var currentSize: CGSize?
    public var color: NSColor = NSColor(0xffbe27) {
        didSet { updateEmitterColor() }
    }

    public var isPlaying: Bool = true {
        didSet {
            if self.isPlaying != oldValue {
                self.emitterLayer.birthRate = self.isPlaying ? 1.0 : 0.0
            }
        }
    }

    public override init() {
        super.init()

        self.addSublayer(self.emitterLayer)

    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {

        let emitter = CAEmitterCell()
        emitter.name = "emitter"
        emitter.contents = StarsButtonEffectLayer.whiteParticle
        emitter.birthRate = 20
        emitter.lifetime = 1.5
        emitter.velocity = 10.0
        emitter.velocityRange = 3
        emitter.scale = 0.1
        emitter.scaleRange = 0.08
        emitter.alphaRange = 0.1
        emitter.emissionRange = .pi * 2.0
        emitter.setValue(3.0, forKey: "mass")
        emitter.setValue(2.0, forKey: "massRange")

        self.currentColor = nil
        updateEmitterColor(emitter: emitter)
    }

    private func updateEmitterColor(emitter: CAEmitterCell? = nil) {
        let shown = theme.contentFilter.apply(color)
        let resolvedColor = shown.cgColor
        guard currentColor != resolvedColor, let emitter = emitter ?? emitterLayer.emitterCells?.first else { return }
        let clearColor = shown.withAlphaComponent(0.0).cgColor
        let behavior = createEmitterBehavior(type: "colorOverLife")
        behavior.setValue([clearColor, resolvedColor, resolvedColor, clearColor], forKey: "colors")
        emitter.setValue([behavior], forKey: "emitterBehaviors")
        emitterLayer.emitterCells = [emitter]
        currentColor = resolvedColor
    }

    public func update(size: CGSize) {
        let needsSetup = self.emitterLayer.emitterCells == nil
        if needsSetup {
            self.setup()
            self.emitterLayer.emitterShape = .circle
            self.emitterLayer.emitterMode = .surface
        } else if color.type != .componentBased {
            updateEmitterColor()
        }
        guard needsSetup || currentSize != size else { return }
        self.emitterLayer.emitterSize = CGSize(width: size.width * 0.7, height: size.height * 0.7)
        self.emitterLayer.frame = CGRect(origin: .zero, size: size)
        self.emitterLayer.emitterPosition = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
        currentSize = size
    }
}
