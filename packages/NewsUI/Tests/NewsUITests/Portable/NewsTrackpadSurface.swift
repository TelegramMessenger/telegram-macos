import LoomCore
import LoomUI

final class NewsTrackpadSurface: LoomViewSurface {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    let session: LoomLayoutSession
    var inputCaptureHint: String?
    weak var view: LoomView?
    private(set) weak var received: AnyObject?
    private weak var touched: Element?
    private var glide: Element?
    private var speed: CGFloat = 0, rest = 0, isMoving = false

    init(_ request: LoomViewSurfaceRequest) {
        session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                    libraries: request.context.libraries, trust: request.trust, maximumElements: request.context.maximumElements, visibleRowsOnly: request.context.virtualizesLists)
    }

    func wear(_ theme: LoomTheme) {}
    func isGliding(_ element: Element) -> Bool { glide === element }
    func isScrollTouched(_ element: Element) -> Bool { touched === element }

    func stopGlide(of element: Element) {
        if !isMoving, isGliding(element) { endGlide() }
    }

    func scroll(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
        received = event
        guard event.eventMomentum.isEmpty else { return true }
        guard let view, let scroll = touched ?? view.firstScroll(), view.rect(of: scroll).contains(point) else { return false }
        if touched == nil {
            endGlide()
            touched = scroll
            view.liveScrolled(scroll, started: true)
        }
        if event.eventPhase == .ended || event.eventPhase == .cancelled {
            touched = nil
            glide = scroll
            if event.eventPhase == .cancelled || rest > 1 { endGlide() }
        } else {
            (speed, rest) = (-event.scrollingDeltaY, 0)
            move(scroll)
        }
        return true
    }

    func step() {
        rest += 1
        guard let scroll = glide else { return }
        speed *= 0.95
        move(scroll)
        if abs(speed) < 0.5 { endGlide() }
    }

    private func endGlide() {
        guard let scroll = glide else { return }
        glide = nil
        view?.liveScrolled(scroll, started: false)
    }

    private func move(_ scroll: Element) {
        isMoving = true
        view?.scrollByUser(scroll, by: speed)
        isMoving = false
    }
}
