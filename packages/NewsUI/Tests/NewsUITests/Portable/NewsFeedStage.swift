import Foundation
import LoomCore
import LoomUI
import XCTest

final class NewsFeedStage {
    let view: LoomView
    private let window: LoomPlatformWindow
    private let trackpad: NewsTrackpadSurface

    init(document: Document, context: LoomUIContext, size: CGSize) {
        window = LoomPlatformWindow(size: size)
        var made: NewsTrackpadSurface?
        let previous = LoomView.makeSurface
        LoomView.makeSurface = {
            let surface = NewsTrackpadSurface($0)
            made = surface
            return surface
        }
        defer { LoomView.makeSurface = previous }
        view = LoomView(document: document, context: context, frame: CGRect(origin: .zero, size: size), trust: .app)
        trackpad = made!
        trackpad.view = view
        window.root.addSubview(view)
    }

    func start(at time: TimeInterval) { trackpad.clock = time }

    func step(_ interval: TimeInterval) {
        trackpad.clock += interval
        trackpad.stepGlide()
        view.advanceScrolling()
        if view.hasPendingUpdate { view.updateNow() }
    }

    func glides(_ scroll: Element) -> Bool { view.isGliding(scroll) }
    func shown(_ scroll: Element) -> CGFloat { view.visualScrollOffset(of: scroll).y }

    func wheel(_ delta: Int32, phase: Int64, momentum: Int64, on scroll: Element, at point: CGPoint?) throws {
        let rect = view.rect(of: scroll)
        let place = view.convert(point ?? CGPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = NewsWheelEvent(delta: CGFloat(delta), phase: try XCTUnwrap(Self.phases[phase]), momentum: try XCTUnwrap(Self.momenta[momentum]), at: place, timestamp: trackpad.clock)
        event.eventWindow = window
        view.scrollWheel(with: event)
        XCTAssertTrue(trackpad.received === event, "the wheel reached the feed")
    }

    private static let phases: [Int64: LoomEventPhase] = [0: [], 1: .began, 2: .changed, 4: .ended, 8: .cancelled, 128: .mayBegin]
    private static let momenta: [Int64: LoomEventPhase] = [0: [], 1: .began, 2: .changed, 3: .ended]
}

private final class NewsWheelEvent: LoomInputEvent {
    let eventKind = LoomEventKind.scroll
    weak var eventWindow: LoomHostWindow?
    let eventPhase: LoomEventPhase, eventMomentum: LoomEventPhase
    let eventModifiers: LoomModifierFlags = []
    let rawScrollDelta: (x: Double, y: Double, count: Int)
    let timestamp: TimeInterval
    let locationInWindow: CGPoint
    let eventNumber = 0, clickCount = 0
    let deltaX: CGFloat = 0, deltaY: CGFloat
    let scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat
    let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = false
    let magnification: CGFloat = 0, rotation: Float = 0
    let keyCode: UInt16 = 0, isARepeat = false
    let characters: String? = nil, charactersIgnoringModifiers: String? = nil

    init(delta: CGFloat, phase: LoomEventPhase, momentum: LoomEventPhase, at point: CGPoint, timestamp: TimeInterval) {
        (deltaY, scrollingDeltaY, rawScrollDelta) = (delta, delta, (0, Double(delta), 0))
        (eventPhase, eventMomentum, locationInWindow, self.timestamp) = (phase, momentum, point, timestamp)
    }
}
