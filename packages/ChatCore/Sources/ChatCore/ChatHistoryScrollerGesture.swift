import AppKit
import LoomUI

public final class ChatHistoryScrollerGesture {
    private weak var view: LoomView?

    public init() {}

    public static func contains(_ point: CGPoint, frame: CGRect, contentHeight: CGFloat, showsIndicator: Bool) -> Bool {
        showsIndicator && contentHeight > frame.height + 1 && frame.contains(point) && point.x >= frame.maxX - 12
    }

    public func handle(_ event: NSEvent, scroller: @autoclosure () -> LoomView?, willBegin: () -> Void) -> Bool {
        switch event.type {
        case .leftMouseDown:
            view = scroller()
            guard let view else { return false }
            willBegin()
            view.mouseDown(with: event)
        case .leftMouseDragged:
            guard let view else { return false }
            view.mouseDragged(with: event)
        case .leftMouseUp:
            guard let view else { return false }
            self.view = nil
            view.mouseUp(with: event)
        case .pressure:
            return view != nil
        default:
            return false
        }
        return true
    }
}
