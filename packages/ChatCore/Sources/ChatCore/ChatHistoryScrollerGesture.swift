import AppKit
import HistoryPointer
import LoomUI

public final class ChatHistoryScrollerGesture {
    private weak var view: LoomView?

    public init() {}

    public static func contains(_ point: CGPoint, frame: CGRect, contentHeight: CGFloat, showsIndicator: Bool) -> Bool {
        HistoryPointer.contains(point, frame: frame, contentHeight: contentHeight, showsIndicator: showsIndicator)
    }

    public func handle(_ event: NSEvent, scroller: @autoclosure () -> LoomView?, willBegin: () -> Void) -> Bool {
        let phase: HistoryPointer
        switch event.type {
        case .leftMouseDown: phase = .down
        case .leftMouseDragged: phase = .drag
        case .leftMouseUp: phase = .up
        case .pressure: phase = .pressure
        default: return false
        }
        guard let view = phase.target(&self.view, hit: scroller) else { return false }
        switch phase {
        case .down:
            willBegin()
            view.mouseDown(with: event)
        case .drag: view.mouseDragged(with: event)
        case .up: view.mouseUp(with: event)
        case .pressure: break
        }
        return true
    }
}
