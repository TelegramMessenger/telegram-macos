import Foundation
@testable import LoomCore
@testable import LoomUI

final class NewsTrackpadSurface: LoomViewSurface {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    let session: LoomLayoutSession
    var inputCaptureHint: String?
    var clock: TimeInterval = 0
    weak var view: LoomView?
    private(set) weak var received: AnyObject?
    private weak var touched: Element?
    private var gesture: LoomTrackpad?
    private var glide: (scroll: Element, plan: LoomGlidePlan, offset: CGFloat)?
    private var isMoving = false

    init(_ request: LoomViewSurfaceRequest) {
        session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                    libraries: request.context.libraries, trust: request.trust, maximumElements: request.context.maximumElements, visibleRowsOnly: request.context.virtualizesLists)
    }

    func wear(_ theme: LoomTheme) {}
    func isGliding(_ element: Element) -> Bool { glide?.scroll === element }
    func isScrollTouched(_ element: Element) -> Bool { touched === element }

    func stopGlide(of element: Element) {
        if !isMoving, isGliding(element) { endGlide() }
    }

    func scroll(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
        received = event
        let sample = event.loomTrackpadSample
        guard event.eventMomentum.isEmpty else {
            absorbMomentum(sample, ended: event.eventMomentum == .ended)
            return true
        }
        guard let view, let scroll = touched ?? view.firstScroll(), view.rect(of: scroll).contains(point) else { return false }
        let phase = event.eventPhase
        if phase == .mayBegin || phase == .began {
            endGlide()
            touch(scroll)
        }
        if phase == .mayBegin || phase == .began || gesture == nil {
            gesture = LoomTrackpad(sample, track(of: scroll), scroll.scrollOffset.y, 2)
            if phase == .mayBegin { return true }
        } else {
            gesture?.receive(sample)
        }
        if phase == .ended || phase == .cancelled {
            lift(scroll)
        } else if let step = gesture?.step(track(of: scroll), scroll.scrollOffset.y) {
            move(scroll, to: CGFloat(step.origin))
        }
        return true
    }

    func stepGlide() {
        guard let (scroll, plan, offset) = glide else { return }
        let shifted = plan.translated(by: scroll.scrollOffset.y - offset, maxY: scroll.maxScrollOffset)
        move(scroll, to: shifted.offset(at: clock))
        glide = (scroll, shifted, scroll.scrollOffset.y)
        if clock >= shifted.finish { endGlide() }
    }

    private func track(of scroll: Element) -> LoomScrollStretch.Track {
        LoomScrollStretch.Track(furthest: scroll.maxScrollOffset, length: scroll.frame.height, start: false, end: false)
    }

    private func touch(_ scroll: Element) {
        guard touched == nil else { return }
        touched = scroll
        view?.liveScrolled(scroll, started: true)
    }

    private func lift(_ scroll: Element) {
        guard let step = gesture?.step(track(of: scroll), scroll.scrollOffset.y, lift: true) else { return }
        let velocity = step.velocity
        move(scroll, to: CGFloat(step.origin))
        touched = nil
        let plan = LoomGlidePlan(at: clock, from: scroll.scrollOffset.y, velocity: CGFloat(velocity), maxY: scroll.maxScrollOffset, clipHeight: scroll.frame.height,
                                 bounceTop: false, bounceBottom: false, scale: 2)
        if velocity != 0, plan.finish > clock {
            glide = (scroll, plan, scroll.scrollOffset.y)
        } else {
            view?.liveScrolled(scroll, started: false)
        }
    }

    private func absorbMomentum(_ sample: LoomTrackpad.Sample, ended: Bool) {
        guard let glide else { return }
        gesture?.receive(sample, momentum: true)
        if ended, gesture?.freezes(glide.scroll.scrollOffset.y) == true { endGlide() }
    }

    private func endGlide() {
        guard let scroll = glide?.scroll else { return }
        glide = nil
        view?.liveScrolled(scroll, started: false)
    }

    private func move(_ scroll: Element, to offset: CGFloat) {
        isMoving = true
        view?.scrollByUser(scroll, by: offset - scroll.scrollOffset.y)
        isMoving = false
    }
}
