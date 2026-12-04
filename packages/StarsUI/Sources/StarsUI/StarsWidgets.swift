import Cocoa
import TGUIKit
import ColorPalette
import TelegramTheme

public let starsGradient = [NSColor(0xFFAC04), NSColor(0xFFCA35)]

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

public struct Star_SliderAmount: Equatable {
    private let sliderSteps: [Int]
    public let maxRealValue: Int
    public let maxSliderValue: Int
    private let isLogarithmic: Bool
    
    public private(set) var realValue: Int
    public private(set) var sliderValue: Int
    
    public var minValue: Int = 1
    
    private static func makeSliderSteps(maxRealValue: Int, isLogarithmic: Bool, minValue: Int = 1) -> [Int] {
        if isLogarithmic {
            var sliderSteps: [Int] = [minValue, 10, 50, 100, 500, 1_000, 2_000, 5_000, 7_500, 10_000 ]
            sliderSteps.removeAll(where: { $0 >= maxRealValue })
            sliderSteps.append(maxRealValue)
            return sliderSteps
        } else {
            return [minValue, maxRealValue]
        }
    }
    
    private static func remapValueToSlider(realValue: Int, maxSliderValue: Int, steps: [Int]) -> Int {
        guard realValue >= steps.first!, realValue <= steps.last! else { return 0 }

        for i in 0 ..< steps.count - 1 {
            if realValue >= steps[i] && realValue <= steps[i + 1] {
                let range = steps[i + 1] - steps[i]
                let relativeValue = realValue - steps[i]
                let stepFraction = Float(relativeValue) / Float(range)
                return Int(Float(i) * Float(maxSliderValue) / Float(steps.count - 1)) + Int(stepFraction * Float(maxSliderValue) / Float(steps.count - 1))
            }
        }
        return maxSliderValue // Return max slider position if value equals the last step
    }

    private static func remapSliderToValue(sliderValue: Int, maxSliderValue: Int, steps: [Int]) -> Int {
        guard sliderValue >= 0, sliderValue <= maxSliderValue else { return steps.first! }

        let stepIndex = Int(Float(sliderValue) / Float(maxSliderValue) * Float(steps.count - 1))
        let fraction = Float(sliderValue) / Float(maxSliderValue) * Float(steps.count - 1) - Float(stepIndex)
        
        if stepIndex >= steps.count - 1 {
            return steps.last!
        } else {
            let range = steps[stepIndex + 1] - steps[stepIndex]
            return steps[stepIndex] + Int(fraction * Float(range))
        }
    }
    
    public init(realValue: Int, maxRealValue: Int, maxSliderValue: Int, isLogarithmic: Bool, minValue: Int = 1) {
        self.sliderSteps = Star_SliderAmount.makeSliderSteps(maxRealValue: maxRealValue, isLogarithmic: isLogarithmic, minValue: minValue)
        self.maxRealValue = maxRealValue
        self.maxSliderValue = maxSliderValue
        self.isLogarithmic = isLogarithmic
        self.minValue = minValue
        
        self.realValue = realValue
        self.sliderValue = Star_SliderAmount.remapValueToSlider(realValue: max(self.realValue, minValue), maxSliderValue: self.maxSliderValue, steps: self.sliderSteps)
    }
    
    public init(sliderValue: Int, maxRealValue: Int, maxSliderValue: Int, isLogarithmic: Bool, minValue: Int = 1) {
        self.sliderSteps = Star_SliderAmount.makeSliderSteps(maxRealValue: maxRealValue, isLogarithmic: isLogarithmic, minValue: minValue)
        self.maxRealValue = maxRealValue
        self.maxSliderValue = maxSliderValue
        self.isLogarithmic = isLogarithmic
        self.minValue = minValue
        
        self.sliderValue = sliderValue
        self.realValue = Star_SliderAmount.remapSliderToValue(sliderValue: self.sliderValue, maxSliderValue: self.maxSliderValue, steps: self.sliderSteps)
    }
    
    public func withRealValue(_ realValue: Int) -> Star_SliderAmount {
        return Star_SliderAmount(realValue: max(realValue, self.minValue), maxRealValue: self.maxRealValue, maxSliderValue: self.maxSliderValue, isLogarithmic: self.isLogarithmic, minValue: self.minValue)
    }
    
    public func withSliderValue(_ sliderValue: Int) -> Star_SliderAmount {
        
        let minSliderValue = self.withRealValue(self.minValue).sliderValue
        
        return Star_SliderAmount(sliderValue: max(sliderValue, minSliderValue), maxRealValue: self.maxRealValue, maxSliderValue: self.maxSliderValue, isLogarithmic: self.isLogarithmic, minValue: self.minValue)
    }
}
