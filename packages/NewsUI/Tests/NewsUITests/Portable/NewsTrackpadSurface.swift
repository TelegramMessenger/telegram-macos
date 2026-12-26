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
    private var gesture: ScrollTrackpadGestureModel?
    private var glide: (scroll: Element, plan: LoomGlidePlan, offset: CGFloat)?
    private var isMoving = false

    init(_ request: LoomViewSurfaceRequest) {
        session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                    libraries: request.context.libraries, trust: request.trust, maximumElements: request.context.maximumElements, visibleRowsOnly: request.context.virtualizesLists)
    }

    func wear(_ theme: LoomTheme) {}
    func isGliding(_ element: Element) -> Bool { glide?.scroll === element }

    func stopGlide(of element: Element) {
        if !isMoving, isGliding(element) { endGlide() }
    }

    func scroll(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
        received = event
        let sample = ScrollGestureVelocityModel.Event(
            acceleratedDeltaX: Double(event.scrollingDeltaX), acceleratedDeltaY: Double(event.scrollingDeltaY),
            unacceleratedDeltaX: event.rawScrollDelta.x, unacceleratedDeltaY: event.rawScrollDelta.y,
            timestamp: event.timestamp, phase: event.eventPhase, momentumPhase: event.eventMomentum, scrollCount: event.rawScrollDelta.count
        )
        guard event.eventMomentum.isEmpty else {
            absorbMomentum(sample)
            return true
        }
        guard let view, let scroll = touched ?? view.firstScroll(), view.rect(of: scroll).contains(point) else { return false }
        let phase = event.eventPhase
        if phase == .mayBegin || phase == .began {
            endGlide()
            touch(scroll)
        }
        if phase == .mayBegin || phase == .began || gesture == nil {
            gesture = ScrollTrackpadGestureModel(origin: Double(scroll.scrollOffset.y), geometry: geometry(of: scroll),
                                                 initialDeltaX: sample.unacceleratedDeltaX, initialDeltaY: sample.unacceleratedDeltaY, timestamp: sample.timestamp)
            if phase == .mayBegin { return true }
        } else {
            gesture?.receive(sample)
        }
        gesture?.geometry = geometry(of: scroll)
        gesture?.moveCanonicalOrigin(to: Double(scroll.scrollOffset.y))
        if phase == .ended || phase == .cancelled {
            lift(scroll)
        } else if let tick = gesture?.synchronize() {
            move(scroll, to: CGFloat(tick.canonicalOrigin))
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

    private func geometry(of scroll: Element) -> ScrollRubberBandModel.Geometry {
        ScrollRubberBandModel.Geometry(minimumOffset: -1e8, maximumOffset: Double(scroll.maxScrollOffset) + 1e8, clipHeight: Double(scroll.frame.height))
    }

    private func touch(_ scroll: Element) {
        guard touched == nil else { return }
        touched = scroll
        view?.liveScrolled(scroll, started: true)
    }

    private func lift(_ scroll: Element) {
        guard let (origin, velocity) = gesture?.lift() else { return }
        move(scroll, to: CGFloat(origin))
        touched = nil
        let plan = LoomGlidePlan(at: clock, from: scroll.scrollOffset.y, velocity: CGFloat(velocity), maxY: scroll.maxScrollOffset, clipHeight: scroll.frame.height,
                                 bounceTop: false, bounceBottom: false, scale: 2)
        if velocity != 0, plan.finish > clock {
            glide = (scroll, plan, scroll.scrollOffset.y)
        } else {
            view?.liveScrolled(scroll, started: false)
        }
    }

    private func absorbMomentum(_ sample: ScrollGestureVelocityModel.Event) {
        guard let glide else { return }
        gesture?.observeMomentum(sample)
        if sample.momentumPhase == .ended, gesture?.systemMomentumEndFreezesGlide(atShownOrigin: Double(glide.scroll.scrollOffset.y)) == true { endGlide() }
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
