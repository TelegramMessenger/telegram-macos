import Foundation
import InputTextView
import LoomCore
import LoomUI
import TelegramTheme

final class StoryInputField: LoomNativeMotionControl, LoomSlotControl {
    let textInteractions = TextView_Interactions()
    let textView: InputEditingSession
    var textHeight: CGFloat = 26 {
        didSet {
            guard textHeight != oldValue else { return }
            textView.view.updateLayout(size: textView.scrollView.frame.size, textHeight: textHeight)
            textView.scrollToCursor()
        }
    }

    init() {
        textView = InputEditingSession(size: CGSize(width: 100, height: 34), interactions: textInteractions)
        textView.inputView.appearance = darkAppearance.colors.appearance
        textView.interactions.max_height = 200
        textView.interactions.min_height = 34
    }

    var nativeHost: LoomHost {
        textView.scrollView
    }

    var followsAncestorMotion: Bool { true }

    var isSingleLine: Bool {
        textView.layout.lineLimit == 1
    }

    private var isFolded = false

    func foldDraft() {
        let layout = textView.layout, all = NSRange(location: 0, length: layout.text.length)
        if isFolded { layout.setInk(nil, in: all) }
        let end = isSingleLine ? layout.lines(in: all).first.map { NSMaxRange($0.range) } ?? all.length : all.length
        isFolded = end < all.length
        if isFolded { layout.setInk(.clear, in: NSRange(location: end, length: all.length - end)) }
    }

    func measuredHeight(width: CGFloat) -> CGFloat {
        return textView.height(for: width)
    }

    func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        let size = slot.frame.size
        guard textView.scrollView.frame.size != size else { return }
        textView.view.updateLayout(size: size, textHeight: textHeight)
    }

    func move(to frame: CGRect, curve: LoomCurve?) {
        LoomViewSlot(textView.scrollView).move(to: frame, curve: curve)
        textView.view.updateLayout(size: frame.size, textHeight: textHeight)
    }
}
