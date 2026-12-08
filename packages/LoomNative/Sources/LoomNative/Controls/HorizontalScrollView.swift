import Cocoa

/// Marker for views that consume horizontal scroll/swipe gestures locally so
/// global window-level swipe handlers (navigation back, chat reply-swipe) must
/// bail when the cursor is over a region the view is actively scrolling.
public protocol HorizontalScrollConsuming: AnyObject {
    func consumesHorizontalScroll(atWindowPoint windowPoint: NSPoint) -> Bool
}

public extension NSView {
    /// Walks self and its superview chain looking for the nearest
    /// `HorizontalScrollConsuming` that claims `windowPoint` (in window coords).
    func enclosingHorizontalScrollConsumer(atWindowPoint windowPoint: NSPoint) -> HorizontalScrollConsuming? {
        var view: NSView? = self
        while let v = view {
            if let consumer = v as? HorizontalScrollConsuming,
               consumer.consumesHorizontalScroll(atWindowPoint: windowPoint) {
                return consumer
            }
            view = v.superview
        }
        return nil
    }
}

//

open class HorizontalScrollView : ScrollView {



    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.hasVerticalScroller = false
        self.verticalScrollElasticity = .none
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }


    override open func scrollWheel(with event: NSEvent) {

        if let applyExternalScroll = self.applyExternalScroll, applyExternalScroll(event) {
            return
        }

        guard let documentView else {
            superview?.scrollWheel(with: event)
            return
        }

        let maxOffset = documentView.frame.width - frame.width
        if maxOffset <= 0 {
            superview?.scrollWheel(with: event)
            return
        }

        var scrollPoint = contentView.bounds.origin
        let isInverted: Bool = System.isScrollInverted
        if event.scrollingDeltaY != 0 && event.scrollingDeltaX == 0 {
            if isInverted {
                scrollPoint.x -= event.scrollingDeltaY
            } else {
                scrollPoint.x += event.scrollingDeltaY
            }
            scrollPoint.x = min(max(0, scrollPoint.x), maxOffset)
            clipView.scroll(to: scrollPoint)
            window?.scrollWheel(with: event)
            return
        }

        if event.scrollingDeltaY != 0 || event.scrollingDeltaX != 0 {
            super.scrollWheel(with: event)
        } else {
            superview?.scrollWheel(with: event)
        }
    }
}
