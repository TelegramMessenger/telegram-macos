import Foundation
import InputTextView
import LoomCore
import LoomUI

final class StoryInputField: LoomNativeMotionControl, LoomHostProvider {
    let textInteractions = TextView_Interactions()
    let textView: InputEditingSession
    var textHeight: CGFloat = 26

    init() {
        textView = InputEditingSession(size: CGSize(width: 100, height: 34), interactions: textInteractions)
        textView.editorAppearance = darkAppearance.colors.appearance.nsAppearance
        textView.interactions.max_height = 200
        textView.interactions.min_height = 34
    }

    var nativeHost: LoomHost {
        textView.scrollView
    }

    var followsAncestorMotion: Bool {
        true
    }

    var isSingleLine: Bool {
        textView.maximumNumberOfLines == 1
    }

    func measuredHeight(width: CGFloat) -> CGFloat {
        return textView.height(for: width)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        guard textView.scrollView.frame.size != size else { return }
        textView.view.updateLayout(size: size, textHeight: textHeight, transition: .immediate)
    }

    func move(to frame: CGRect, curve: LoomCurve?) {
        let transition: ContainedViewLayoutTransition = curve == nil ? .immediate : .animated(duration: 0.2, curve: .easeOut)
        textView.updateLayout(frame: frame, textHeight: textHeight, transition: transition)
    }
}
