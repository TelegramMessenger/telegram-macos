import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext

class EntertainmentHostedPageControl: LoomNativeControl {
    let view: NSView
    private var scrollResponder: EntertainmentPageScrollResponder?

    var followsAncestorMotion: Bool { true }

    init(hosting view: NSView) {
        self.view = view
    }

    deinit {
        if let scrollResponder, view.nextResponder === scrollResponder {
            view.nextResponder = scrollResponder.nextResponder
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if let scrollResponder, view.nextResponder === scrollResponder { return }
        let scrollResponder = self.scrollResponder ?? EntertainmentPageScrollResponder()
        self.scrollResponder = scrollResponder
        scrollResponder.nextResponder = view.nextResponder
        view.nextResponder = scrollResponder
    }
}

private final class EntertainmentPageScrollResponder: NSResponder {
    private var horizontalGesture: Bool?

    override func scrollWheel(with event: NSEvent) {
        let deltaX = event.scrollingDeltaX
        let deltaY = event.scrollingDeltaY
        let isDiscrete = event.phase.isEmpty && event.momentumPhase.isEmpty
        if isDiscrete {
            horizontalGesture = nil
        } else if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            horizontalGesture = nil
        }
        if horizontalGesture == nil, deltaX != 0 || deltaY != 0 {
            horizontalGesture = abs(deltaX) > abs(deltaY)
        }
        let swallows = horizontalGesture == true
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) || event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
            horizontalGesture = nil
        }
        if swallows {
            return
        }
        super.scrollWheel(with: event)
    }
}
