import Cocoa
import LoomAppKit; import Colors; import ColorEquality
import LoomUI
import TelegramTheme

public final class StarsButtonEffectLayer {
    public struct Configuration {
        public var birthRate: Float = 20
        public var lifetime: Float = 1.5
        public var velocity: CGFloat = 10
        public var velocityRange: CGFloat = 3
        public var scale: CGFloat = 0.1
        public var scaleRange: CGFloat = 0.08
        public var alphaRange: Float = 0.1
        public var emissionLongitude: CGFloat = 0
        public var emissionRange: CGFloat = .pi * 2
        public var contentsScale: CGFloat = 1
        public var layerBirthRate: Float = 1
        public var mass: Double = 3
        public var massRange: Double = 2
        public var color = NSColor(0xffbe27)
        public var colorStops: [CGFloat] = [0, 1, 1, 0]
        public var shape: CAEmitterLayerEmitterShape = .circle
        public var mode: CAEmitterLayerEmitterMode = .surface
        public var area = CGSize(width: 0.7, height: 0.7)
        public var center = CGPoint(x: 0.5, y: 0.5)

        public init() {}
    }

    fileprivate static let whiteParticle: CGImage = TelegramThemeHooks.shared.image(.starReactionParticle).precomposed(.white)

    public let layer: CALayer = SimpleLayer()
    public let emitterLayer = CAEmitterLayer()

    private let configuration: Configuration
    private var currentColor: CGColor?
    private var currentSize: CGSize?
    public var color: NSColor {
        didSet { updateEmitterColor() }
    }

    public var isPlaying: Bool = true {
        didSet {
            if self.isPlaying != oldValue {
                self.emitterLayer.birthRate = self.isPlaying ? configuration.layerBirthRate : 0
            }
        }
    }

    public convenience init() {
        self.init(configuration: Configuration())
    }

    public init(configuration: Configuration) {
        self.configuration = configuration
        self.color = configuration.color
        if emitterLayer.birthRate != configuration.layerBirthRate {
            emitterLayer.birthRate = configuration.layerBirthRate
        }
        layer.addSublayer(emitterLayer)
    }

    public var frame: CGRect {
        get { layer.frame }
        set { layer.frame = newValue }
    }

    private func setup() {

        let emitter = CAEmitterCell()
        emitter.name = "emitter"
        emitter.contents = StarsButtonEffectLayer.whiteParticle
        emitter.birthRate = configuration.birthRate
        emitter.lifetime = configuration.lifetime
        emitter.velocity = configuration.velocity
        emitter.velocityRange = configuration.velocityRange
        emitter.scale = configuration.scale
        emitter.scaleRange = configuration.scaleRange
        emitter.alphaRange = configuration.alphaRange
        emitter.emissionLongitude = configuration.emissionLongitude
        emitter.emissionRange = configuration.emissionRange
        emitter.contentsScale = configuration.contentsScale
        emitter.setValue(configuration.mass, forKey: "mass")
        emitter.setValue(configuration.massRange, forKey: "massRange")

        self.currentColor = nil
        updateEmitterColor(emitter: emitter)
    }

    private func updateEmitterColor(emitter: CAEmitterCell? = nil) {
        let shown = theme.contentFilter.apply(color)
        let resolvedColor = shown.cgColor
        guard currentColor != resolvedColor, let emitter = emitter ?? emitterLayer.emitterCells?.first else { return }
        let colors = configuration.colorStops.map { stop in
            stop == 1 ? resolvedColor : shown.withAlphaComponent(shown.alphaComponent * stop).cgColor
        }
        emitter.setColorsOverLife(colors)
        emitterLayer.emitterCells = [emitter]
        currentColor = resolvedColor
    }

    public func update(size: CGSize) {
        let needsSetup = self.emitterLayer.emitterCells == nil
        if needsSetup {
            self.setup()
            self.emitterLayer.emitterShape = configuration.shape
            self.emitterLayer.emitterMode = configuration.mode
        } else if color.type != .componentBased {
            updateEmitterColor()
        }
        guard needsSetup || currentSize != size else { return }
        self.emitterLayer.emitterSize = CGSize(width: size.width * configuration.area.width, height: size.height * configuration.area.height)
        self.emitterLayer.frame = CGRect(origin: .zero, size: size)
        self.emitterLayer.emitterPosition = CGPoint(x: size.width * configuration.center.x, y: size.height * configuration.center.y)
        currentSize = size
    }
}
