import TGUIKit
import Cocoa

public class MonoforumHorizontalView : View {
    private var loom: ChatHeaderMonoforumLoomView?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func set(items: [MonoforumItem], selected: Int64?, chatInteraction: ChatInteraction, animated: Bool) {
        if loom == nil, let view = ChatHeaderMonoforumLoom.make(chatInteraction, frame: bounds) {
            loom = view
            addSubview(view)
        }
        loom?.update(items: items, selected: selected)
    }

    public override func layout() {
        super.layout()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        if let loom {
            transition.updateFrame(view: loom, frame: size.bounds)
            loom.updateLayout(size: size, transition: transition)
        }
    }
}
