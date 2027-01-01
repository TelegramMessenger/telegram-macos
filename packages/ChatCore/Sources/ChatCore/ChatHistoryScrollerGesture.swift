import Foundation
import PlatformServices
import HistoryPointer
import LoomUI

public final class ChatHistoryScrollerGesture {
    private weak var view: (any LoomPageView)?

    public init() {}

    public static func contains(_ point: CGPoint, frame: CGRect, contentHeight: CGFloat, showsIndicator: Bool) -> Bool {
        HistoryPointer.contains(point, frame: frame, contentHeight: contentHeight, showsIndicator: showsIndicator)
    }

    public func handle(_ event: PlatformInputEvent, scroller: @autoclosure () -> (any LoomPageView)?, willBegin: () -> Void) -> Bool {
        let phase: HistoryPointer
        switch event.kind {
        case .mouseDown: phase = .down
        case .mouseDragged: phase = .drag
        case .mouseUp: phase = .up
        case .pressure: phase = .pressure
        default: return false
        }
        guard let view = phase.target(&self.view, hit: scroller) else { return false }
        if case .down = phase { willBegin() }
        view.deliver(event)
        return true
    }
}
