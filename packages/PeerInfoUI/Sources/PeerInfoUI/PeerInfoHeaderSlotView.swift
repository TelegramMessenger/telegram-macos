import Cocoa
import TGUIKit

final class PeerInfoHeaderSlotView: View {
    var contentSize: NSSize?
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        autoresizesSubviews = false
        isEventLess = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var content: NSView? {
        subviews.first
    }

    func host(_ view: NSView) {
        if view.superview !== self {
            removeAllSubviews()
            view.removeFromSuperview()
            addSubview(view)
        }
        layoutContent()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutContent()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        layoutContent()
    }

    override func layout() {
        super.layout()
        layoutContent()
    }

    func layoutContent() {
        guard let content else { return }
        let frame = bounds
        if content.frame != frame {
            content.frame = frame
        }
        if let contentSize, content.bounds.size != contentSize {
            content.setBoundsSize(contentSize)
        }
    }
}
