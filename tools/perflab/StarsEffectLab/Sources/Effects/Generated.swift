import AppKit
import TGUIKit
import QuartzCore
public final class CandidateStarsEffectLayer: SimpleLayer {
    private static let particleImage: CGImage? = {
        guard let path = Bundle.module.path(forResource: "particle", ofType: "png") else { return nil }
        return NSImage(contentsOfFile: path)?._cgImage
    }()

    private let emitterLayer = CAEmitterLayer()
    private let emitter = CAEmitterCell()
    private var currentColor: CGColor?
    private var currentSize: CGSize?
    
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
    
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setup() {
        emitter.name = "emitter"
        emitter.contents = CandidateStarsEffectLayer.particleImage
        emitter.birthRate = 6.0
        emitter.lifetime = 1.5
        emitter.velocity = 0.1
        emitter.scaleRange = 0.02
        emitter.alphaRange = 0.1
        emitter.emissionRange = .pi * 2.0
        
        
    }
    
    public func update(color: NSColor, size: CGSize) {
        let resolvedColor = color.cgColor
        let needsSetup = self.emitterLayer.emitterCells == nil
        let colorChanged = self.currentColor != resolvedColor
        let sizeChanged = self.currentSize != size
        guard needsSetup || colorChanged || sizeChanged else {
            return
        }
        if needsSetup {
            self.setup()
            self.emitterLayer.emitterShape = .circle
            self.emitterLayer.emitterMode = .surface
        }
        
        if needsSetup || colorChanged {
            let clearColor = color.withAlphaComponent(0.0).cgColor
            let visibleColor = color.withAlphaComponent(0.58).cgColor
            let staticColorBehavior = createEmitterBehavior(type: "colorOverLife")
            staticColorBehavior.setValue([clearColor, visibleColor, visibleColor, clearColor], forKey: "colors")
            emitter.setValue([staticColorBehavior], forKey: "emitterBehaviors")
        }
        if needsSetup || sizeChanged {
            emitter.scale = (size.width / 32.0) * 0.12
            self.emitterLayer.emitterSize = size
            self.emitterLayer.frame = CGRect(origin: .zero, size: size)
            self.emitterLayer.emitterPosition = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
        }
        self.emitterLayer.emitterCells = [emitter]
        self.emitterLayer.seed = UInt32.random(in: .min ..< .max)
        self.currentColor = resolvedColor
        self.currentSize = size
    }
}



public final class ReferenceStarsEffectLayer: SimpleLayer {
    private static let particleImage: CGImage? = {
        guard let path = Bundle.module.path(forResource: "particle", ofType: "png") else { return nil }
        return NSImage(contentsOfFile: path)?._cgImage
    }()

    private let emitterLayer = CAEmitterLayer()
    private let emitter = CAEmitterCell()
    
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
    
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setup(color: NSColor, size: CGSize) {
        emitter.name = "emitter"
        emitter.contents = ReferenceStarsEffectLayer.particleImage
        emitter.birthRate = 6.0
        emitter.lifetime = 1.5
        emitter.velocity = 0.1
        emitter.scale = (size.width / 32.0) * 0.12
        emitter.scaleRange = 0.02
        emitter.alphaRange = 0.1
        emitter.emissionRange = .pi * 2.0
        
        
    }
    
    public func update(color: NSColor, size: CGSize) {
        if self.emitterLayer.emitterCells == nil {
            self.setup(color: color, size: size)
        }
        
        let staticColors: [Any] = [
            color.withAlphaComponent(0.0).cgColor,
            color.withAlphaComponent(0.58).cgColor,
            color.withAlphaComponent(0.58).cgColor,
            color.withAlphaComponent(0.0).cgColor
        ]
        let staticColorBehavior = createEmitterBehavior(type: "colorOverLife")
        staticColorBehavior.setValue(staticColors, forKey: "colors")
        emitter.setValue([staticColorBehavior], forKey: "emitterBehaviors")
        self.emitterLayer.emitterCells = [emitter]
        
        self.emitterLayer.seed = UInt32.random(in: .min ..< .max)
        self.emitterLayer.emitterShape = .circle
        self.emitterLayer.emitterSize = size
        self.emitterLayer.emitterMode = .surface
        self.emitterLayer.frame = CGRect(origin: .zero, size: size)
        self.emitterLayer.emitterPosition = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
    }
}



