import Foundation
import ColorPalette
import LoomAppKit; import Colors; import TelegramTheme
import LocalAnimations

public final class SliderContextMenuItem: ContextMenuItem {
    private let didUpdateValue: ((CGFloat, Bool) -> Void)?
    private var current: CGFloat, scrubbing = false
    public init(volume: CGFloat, _ didUpdateValue: ((CGFloat, Bool) -> Void)? = nil) {
        (self.current, self.didUpdateValue) = (volume, didUpdateValue)
        super.init("")
    }

    public override var rowFields: [String: Any] {
        let palette = (owningMenu?.presentationPalette as? ColorPalette) ?? PresentationTheme.current.colors
        return [
            "row": "slider", "lottieOn": LocalAnimatedSticker.menu_speaker.rawValue, "lottieOff": LocalAnimatedSticker.menu_speaker_muted.rawValue,
            "slider": ["min": 0, "max": 2, "value": current, "line": palette.grayIcon.withAlphaComponent(0.14).darker(amount: 0.4)], "label": L.voiceOver.commonVolume,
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
