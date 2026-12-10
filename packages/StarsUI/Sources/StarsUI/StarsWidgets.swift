import Cocoa
import TGUIKit
import ColorPalette
import TelegramTheme
import SceneEffects

public let starsGradient = [NSColor(0xFFAC04), NSColor(0xFFCA35)]

public typealias StarsButtonEffectLayer = SceneEffects.StarsButtonEffectLayer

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
