import Foundation
import ColorPalette
import LoomAppKit; import Colors; import TelegramTheme
import LocalAnimations

public final class SliderContextMenuItem : ContextMenuItem {
    private let didUpdateValue:((CGFloat, Bool)->Void)?
    private let drawable, drawable_muted: LocalAnimatedSticker
    private let minValue, maxValue: CGFloat, midValue: CGFloat?
    public init(volume: CGFloat, minValue: CGFloat = 0, maxValue: CGFloat = 2.0, midValue: CGFloat? = nil, drawable: LocalAnimatedSticker = .menu_speaker, drawable_muted: LocalAnimatedSticker = .menu_speaker_muted, _ didUpdateValue:((CGFloat, Bool)->Void)? = nil) {
        self.minValue = minValue
        self.maxValue = maxValue
        self.midValue = midValue
        self.didUpdateValue = didUpdateValue
        self.drawable = drawable
        self.drawable_muted = drawable_muted
        self.current = volume
        super.init("")
    }

    private var current: CGFloat
    private var scrubbing = false
    public override var rowFields: [String: Any] {
        let presentation = (owningMenu?.presentationPalette as? ColorPalette) ?? PresentationTheme.current.colors
        var slider: [String: Any] = ["min": minValue, "max": maxValue, "value": current, "line": presentation.grayIcon.withAlphaComponent(0.14).darker(amount: 0.4),]
        if let midValue { slider["mid"] = midValue }
        return [
            "row": "slider", "lottieOn": drawable.rawValue, "lottieOff": drawable_muted.rawValue, "slider": slider,
            "label": L.voiceOver.commonVolume,
        ]
    }

    public override func rowEvent(_ name: String, value: Any?) -> Bool {
        switch name {
        case "sliderStart": scrubbing = true
        case "slider":
            guard let value = (value as? Double) ?? (value as? Int).map(Double.init) else { return false }
            current = CGFloat(value)
            didUpdateValue?(current, !scrubbing)
        case "sliderEnd":
            scrubbing = false
            didUpdateValue?(current, true)
        default: break
        }
        return false
    }

}
