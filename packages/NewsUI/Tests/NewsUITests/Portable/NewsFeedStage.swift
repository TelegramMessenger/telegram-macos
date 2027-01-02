import LoomCore
import LoomUI
import PlatformServices
import XCTest

final class NewsFeedStage {
    let view: LoomView
    private let window: LoomPlatformWindow
    private let trackpad: NewsTrackpadSurface
    private var clock: TimeInterval = 0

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

    func start(at time: TimeInterval) { clock = time }

    func step(_ interval: TimeInterval) {
        clock += interval
        trackpad.step()
        view.advanceScrolling()
        if view.hasPendingUpdate { view.updateNow() }
    }

    func wheel(_ delta: Int32, phase: Int64, momentum: Int64, on scroll: Element, at point: CGPoint?) throws {
        let rect = view.rect(of: scroll)
        let place = view.convert(point ?? CGPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = try XCTUnwrap(DesktopInputEvent(typeMask: PlatformEventKind.scroll.mask, kind: .scroll, timestamp: clock, scrollingDeltaY: CGFloat(delta), hasPreciseScrollingDeltas: true, location: place,
                                                    scrollPhase: XCTUnwrap(Self.phases[phase]), momentumScrollPhase: XCTUnwrap(Self.momenta[momentum]), deltaY: CGFloat(delta)).loomEvent)
        view.scrollWheel(with: event)
        XCTAssertTrue(trackpad.received === event, "the wheel reached the feed")
    }

    private static let phases: [Int64: PlatformScrollPhase] = [0: .none, 1: .began, 2: .active, 4: .ended, 8: .cancelled, 128: .mayBegin]
    private static let momenta: [Int64: PlatformScrollPhase] = [0: .none, 1: .began, 2: .active, 3: .ended]
}
