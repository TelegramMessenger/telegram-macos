import Foundation

import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Cocoa
import LocalAnimations
import Localization



public final class SliderContextMenuItem : ContextMenuItem {
    private let didUpdateValue:((CGFloat, Bool)->Void)?
    private let volume: CGFloat
    private let drawable: LocalAnimatedSticker
    private let drawable_muted: LocalAnimatedSticker
    private let minValue: CGFloat
    private let maxValue: CGFloat
    private let midValue: CGFloat?
    public init(volume: CGFloat, minValue: CGFloat = 0, maxValue: CGFloat = 2.0, midValue: CGFloat? = nil, drawable: LocalAnimatedSticker = .menu_speaker, drawable_muted: LocalAnimatedSticker = .menu_speaker_muted, _ didUpdateValue:((CGFloat, Bool)->Void)? = nil) {
        self.volume = volume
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

    private lazy var control: ContextMenuRowView = ContextMenuRowView(size: NSMakeSize(159, 26), interactive: true, make: { [weak self] in
        let view = VolumeMenuItemView(frame: NSMakeRect(0, 0, 159, 26))
        guard let self else { return view }
        let presentation = (self.menu as? ContextMenu)?.presentation ?? .current(PresentationTheme.current.colors)
        view.minValue = self.minValue
        view.maxValue = self.maxValue
        view.middleValue = self.midValue
        view.value = self.current
        view.lineColor = presentation.borderColor.darker(amount: 0.4)
        view.blobColor = presentation.textColor
        view.didUpdateValue = { [weak self] value, sync in
            guard let self else { return }
            self.didUpdateValue?(value, sync)
            let flipped = (value > 0) != (self.current > 0)
            self.current = value
            if flipped {
                self.redraw?()
            }
        }
        return view
    })

    public override var rowFields: [String: Any] {
        return [
            "row": "slider",
            "lottieOn": drawable.rawValue,
            "lottieOff": drawable_muted.rawValue,
            "on": current > 0,
            "slider": control,
            "label": L.voiceOver.commonVolume,
            "value": "\(Int((current * 100).rounded()))%",
        ]
    }
    
    public required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
        
}






