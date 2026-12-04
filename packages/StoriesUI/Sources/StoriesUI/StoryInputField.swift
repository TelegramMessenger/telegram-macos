import Cocoa
import TGUIKit
import TGModernGrowingTextView
import InputTextView
import InputView
import LoomCore
import LoomUI

final class StoryInputFieldContainer: View {
    weak var owner: StoryInputField?

    override func layout() {
        super.layout()
        owner?.layoutText(transition: .immediate)
    }
}

final class StoryInputNativeHolder: LoomNativeControl {
    let view: NSView

    init(view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

final class StoryInputField: LoomNativeMotionControl {
    let textInteractions = TextView_Interactions()
    let textView: UITextView
    let container = StoryInputFieldContainer(frame: .zero)
    var textHeight: CGFloat = 26

    init() {
        textView = UITextView(frame: NSMakeRect(0, 0, 100, 34), interactions: textInteractions)
        container.owner = self
        container.layer?.masksToBounds = false
        container.addSubview(textView)
        textView.inputView.appearance = darkAppearance.appearance
        textView.interactions.max_height = 200
        textView.interactions.min_height = 34
    }

    var view: NSView {
        container
    }

    var isSingleLine: Bool {
        textView.inputView.textContainer?.maximumNumberOfLines == 1
    }

    func measuredHeight(width: CGFloat) -> CGFloat {
        return textView.height(for: width)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }

    func move(to frame: CGRect, curve: LoomCurve?) {
        let transition: ContainedViewLayoutTransition = curve == nil ? .immediate : .animated(duration: 0.2, curve: .easeOut)
        transition.updateFrame(view: container, frame: frame)
        layoutText(transition: transition)
    }

    func layoutText(transition: ContainedViewLayoutTransition) {
        let size = container.bounds.size
        transition.updateFrame(view: textView, frame: size.bounds)
        textView.updateLayout(size: size, textHeight: textHeight, transition: transition)
    }
}
