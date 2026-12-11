import AppKit
import XCTest
import TGUIKit
import InputDataUI
import Localization
import LoomCore
import LoomUI
@testable import CallVideoLayer
@testable import PrivateCallScreen

private final class FlippedContainer: NSView {
    override var isFlipped: Bool { true }
}

final class PeerCallLoomVideoTests: XCTestCase {
    static let behaviors = [
        "1. The large video fills the window; the small video is peerCallSmallVideoSize (fitted into 190x190) 10 pt inside the bottom-right corner, or the corner the user dropped it in (topLeft 10,10; topRight; bottomLeft; bottomRight)",
        "2. A conference call's first state puts the small video top right",
        "3. While a large video is shown, a black 0.7 fill and the .dark withinWindow material sit under the videos (material above the fill); both leave with a 0.2 s easeOut fade and come back without one",
        "4. The small video is drawn above the large one, also after a swap; the views are the call's own CallVideoViews, never re-created, 10 pt corner radius small and 0 large, never taking clicks themselves",
        "5. A click on the small video swaps the videos: the tapped video's source (incoming or outgoing) runs the legacy swap, smallVideo becomes the other source",
        "6. Clicks over the large video pass through to the window, so it still drags the window",
        "7. Dragging the small video moves it with the pointer without animation; the release snaps it to the corner of the window quarter under the pointer (left of the middle is left, below the middle is bottom) and lays out with the TGUIKit spring over 0.35 s when the release differs from the press point",
        "8. Moves follow the layout transition: the TGUIKit spring with its duration on state changes (0.2 s), at once on resizes; a video fades in only when the update animates and fades out over 0.2 s",
        "9. A video shows only once it has video metrics, waiting for the first frame",
        "10. Resizing PeerCallScreenView immediately resizes the hosted large video and moves the small video to its corner, and window occlusion pauses and resumes both CallVideoViews",
        "11. A layout pass that changes nothing (PeerCallScreenView.layout runs updateLayout(.immediate) after every animated state) does not cancel the running animation",
        "12. The small video drags from the first moved pixel with no threshold: a press, a 1 pt move and a release re-snaps it to its corner and never swaps",
        "13. The chrome is drawn above the hosted videos: it sits in the raised layer view, above every video view, in the same LoomView",
        "14. The captions are laid out around the picture-in-picture video the document positions: on the side of the window the preview is not on, never over it",
    ]

    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: _NSLocalizedString) }
    private var windows: [NSWindow] = []

    override class func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func video(_ width: CGFloat, _ height: CGFloat) -> CallVideoView {
        let view = CallVideoView(frame: .zero)
        view.videoMetrics = .init(resolution: CGSize(width: width, height: height), rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
        return view
    }

    private final class Events {
        var swaps: [Bool] = []
        var snaps: [String] = []
    }

    private func makeHost(_ events: Events, snapped: ((PeerCallSurfaceHost, String) -> Void)? = nil) throws -> (PeerCallSurfaceHost, LoomView, NSWindow) {
        var hostRef: PeerCallSurfaceHost?
        let host = try XCTUnwrap(PeerCallSurfaceHost(environment: environment, swap: { events.swaps.append($0) }, snap: { corner in
            events.snaps.append(corner)
            if let host = hostRef { snapped?(host, corner) }
        }))
        hostRef = host
        let container = FlippedContainer(frame: NSRect(x: 0, y: 0, width: 720, height: 560))
        let window = NSWindow(contentRect: container.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = container
        host.frame = container.bounds
        container.addSubview(host)
        windows.append(window)
        return (host, try XCTUnwrap(host.loomView), window)
    }

    private func rect(_ loomView: LoomView, _ id: String) throws -> NSRect {
        loomView.rect(of: try XCTUnwrap(loomView.element(withId: id), id))
    }

    private func hosted(_ loomView: LoomView) -> [CallVideoView] {
        loomView.subviews.compactMap { $0 as? CallVideoView }
    }

    private func mouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) -> NSEvent {
        let location = NSPoint(x: point.x, y: (window.contentView?.frame.height ?? 0) - point.y)
        return NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testLayoutCornersAndBackgrounds() throws {
        let events = Events()
        let (host, loomView, _) = try makeHost(events)
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        host.update(duration: 0, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        XCTAssertEqual(try rect(loomView, "video_v1"), NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[0])
        XCTAssertEqual(try rect(loomView, "video_v2"), NSRect(x: 720 - 190 - 10, y: 560 - 106 - 10, width: 190, height: 106), Self.behaviors[0])
        XCTAssertEqual(incoming.frame, NSRect(x: 0, y: 0, width: 720, height: 560))
        XCTAssertEqual(outgoing.frame, NSRect(x: 520, y: 444, width: 190, height: 106))
        for (corner, origin) in [("topLeft", NSPoint(x: 10, y: 10)), ("topRight", NSPoint(x: 520, y: 10)), ("bottomLeft", NSPoint(x: 10, y: 444)), ("bottomRight", NSPoint(x: 520, y: 444))] {
            host.update(duration: 0, corner: corner, large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
            loomView.updateNow()
            XCTAssertEqual(try rect(loomView, "video_v2").origin, origin, "\(corner): " + Self.behaviors[0])
            XCTAssertEqual(outgoing.frame.origin, origin)
        }
        XCTAssertEqual(hosted(loomView).map(ObjectIdentifier.init), [ObjectIdentifier(incoming), ObjectIdentifier(outgoing)], Self.behaviors[3])
        XCTAssertEqual(outgoing.layer?.cornerRadius, 10, Self.behaviors[3])
        XCTAssertEqual(incoming.layer?.cornerRadius, 0, Self.behaviors[3])
        XCTAssertFalse(incoming.userInteractionEnabled, Self.behaviors[3])
        XCTAssertFalse(outgoing.userInteractionEnabled, Self.behaviors[3])

        let dim = try XCTUnwrap(loomView.element(withId: "videoDim"))
        let backdrop = try XCTUnwrap(loomView.element(withId: "videoBackdrop"))
        XCTAssertEqual(loomView.rect(of: dim), NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[2])
        XCTAssertEqual(loomView.rect(of: backdrop), NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[2])
        guard case let .record(material) = backdrop.style.backdrop else { return XCTFail(Self.behaviors[2]) }
        XCTAssertEqual(material["material"], .string("dark"), Self.behaviors[2])
        XCTAssertEqual(dim.style.transition, "|fade", Self.behaviors[2])
        XCTAssertEqual(backdrop.style.transition, "|fade", Self.behaviors[2])
        XCTAssertEqual(dim.style.animation, 0.2, Self.behaviors[2])
        let children = try XCTUnwrap(dim.parent?.children)
        XCTAssertLessThan(try XCTUnwrap(children.firstIndex { $0 === dim }), try XCTUnwrap(children.firstIndex { $0 === backdrop }), Self.behaviors[2])

        host.update(duration: 0.2, corner: "bottomRight", large: nil, small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        XCTAssertNil(loomView.element(withId: "videoDim"), Self.behaviors[2])
        XCTAssertNil(loomView.element(withId: "videoBackdrop"), Self.behaviors[2])
    }

    func testSwapKeepsTheViewsAndTheSmallOneOnTop() throws {
        let events = Events()
        let (host, loomView, _) = try makeHost(events)
        let incoming = video(1280, 720)
        let outgoing = video(720, 1280)
        host.update(duration: 0, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        host.update(duration: 0.2, corner: "bottomRight", large: .init(view: outgoing, isIncoming: false), small: .init(view: incoming, isIncoming: true))
        loomView.updateNow()
        XCTAssertEqual(hosted(loomView).map(ObjectIdentifier.init), [ObjectIdentifier(outgoing), ObjectIdentifier(incoming)], Self.behaviors[3])
        XCTAssertEqual(try rect(loomView, "video_v1"), NSRect(x: 520, y: 444, width: 190, height: 106), Self.behaviors[3])
        XCTAssertEqual(try rect(loomView, "video_v2"), NSRect(x: 0, y: 0, width: 720, height: 560), Self.behaviors[3])
        XCTAssertEqual(outgoing.layer?.cornerRadius, 0)
        XCTAssertEqual(incoming.layer?.cornerRadius, 10)
        let media = try XCTUnwrap(loomView.element(withId: "video_v1"))
        XCTAssertEqual(media.style.transition, "fade|fade/0.2", Self.behaviors[7])
        XCTAssertEqual(media.style.animationCurve?.kind, .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), Self.behaviors[7])
        XCTAssertEqual(media.style.animation, 0.2, accuracy: 0.0001, Self.behaviors[7])
        host.update(duration: 0, corner: "bottomRight", large: .init(view: outgoing, isIncoming: false), small: .init(view: incoming, isIncoming: true))
        loomView.updateNow()
        XCTAssertEqual(loomView.element(withId: "video_v1")?.style.animation ?? 0, 0.2, accuracy: 0.0001, Self.behaviors[10])
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        host.update(duration: 0, corner: "bottomRight", large: .init(view: outgoing, isIncoming: false), small: .init(view: incoming, isIncoming: true))
        loomView.updateNow()
        XCTAssertEqual(loomView.element(withId: "video_v1")?.style.transition, "|fade/0.2", Self.behaviors[7])
        XCTAssertEqual(loomView.element(withId: "video_v1")?.style.animation, 0, Self.behaviors[7])
    }

    func testOnlyALayoutChangeOrASnapPublishes() throws {
        let (host, loomView, _) = try makeHost(Events())
        let outgoing = video(1280, 720)
        let small = PeerCallVideoLoomLibrary.Video(view: outgoing, isIncoming: false)
        host.update(duration: 0.2, corner: "bottomRight", large: nil, small: small)
        loomView.updateNow()
        let initial = try XCTUnwrap(loomView.runtime.value(of: "video"))
        XCTAssertEqual(loomView.element(withId: "video_v1")?.style.animation, 0.2)

        outgoing.videoMetrics = .init(resolution: CGSize(width: 640, height: 360), rotationAngle: 0, followsDeviceOrientation: false, sourceId: 0)
        host.update(duration: 0, corner: "bottomRight", large: nil, small: small)
        loomView.updateNow()
        XCTAssertEqual(loomView.runtime.value(of: "video"), initial, Self.behaviors[10])
        host.update(duration: 0.2, corner: "bottomRight", large: nil, small: small, force: true)
        loomView.updateNow()
        XCTAssertEqual(loomView.runtime.value(of: "video"), initial)

        host.update(duration: PeerCallVideoLoomLibrary.snapDuration, corner: "bottomRight", large: nil, small: small, force: true)
        loomView.updateNow()
        XCTAssertEqual(loomView.element(withId: "video_v1")?.style.animation, PeerCallVideoLoomLibrary.snapDuration, Self.behaviors[6])
        host.update(duration: 0, corner: "topLeft", large: nil, small: small)
        loomView.updateNow()
        XCTAssertEqual(try rect(loomView, "video_v1"), NSRect(x: 10, y: 10, width: 190, height: 106), Self.behaviors[7])
    }

    func testTapSwapsAndTheLargeVideoPassesClicksThrough() throws {
        let events = Events()
        let (host, loomView, window) = try makeHost(events)
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        host.update(duration: 0, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        let pip = NSPoint(x: 615, y: 497)
        XCTAssertTrue(host.hitTest(pip) === host, Self.behaviors[4])
        XCTAssertNil(host.hitTest(NSPoint(x: 200, y: 200)), Self.behaviors[5])
        XCTAssertFalse(host.mouseDownCanMoveWindow)
        host.mouseDown(with: mouse(.leftMouseDown, at: pip, in: window))
        host.mouseUp(with: mouse(.leftMouseUp, at: pip, in: window))
        XCTAssertEqual(events.swaps, [false], Self.behaviors[4])
        XCTAssertEqual(events.snaps, [])
    }

    func testOnlyThePreviewHandleOffersAccessibilitySwap() throws {
        let events = Events()
        let (host, loomView, window) = try makeHost(events)
        let incoming = video(1280, 720)
        let outgoing = video(720, 1280)
        host.update(duration: 0, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()

        let children = try XCTUnwrap(loomView.accessibilityChildren())
        let previews = children.compactMap { $0 as? NSAccessibilityElement }.filter { $0.accessibilityRole() == .button && ($0.accessibilityLabel()?.isEmpty ?? true) }
        XCTAssertEqual(previews.count, 1)
        let preview = try XCTUnwrap(previews.first)
        XCTAssertEqual(preview.accessibilityRole(), .button)
        XCTAssertTrue(preview.accessibilityLabel()?.isEmpty ?? true)
        XCTAssertEqual(preview.accessibilityFrame(), window.convertToScreen(loomView.convert(outgoing.frame, to: nil)))
        XCTAssertTrue(preview.accessibilityPerformPress())
        XCTAssertEqual(events.swaps, [false])
        XCTAssertTrue(events.snaps.isEmpty)
    }

    func testDragMovesWithThePointerAndSnapsToTheReleaseQuarter() throws {
        let events = Events()
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        let (host, loomView, window) = try makeHost(events, snapped: { host, corner in
            host.update(duration: PeerCallVideoLoomLibrary.snapDuration, corner: corner, large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        })
        host.update(duration: 0, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        let start = NSPoint(x: 615, y: 497)
        host.mouseDown(with: mouse(.leftMouseDown, at: start, in: window))
        host.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: 515, y: 397), in: window))
        XCTAssertEqual(try rect(loomView, "video_v2").origin, NSPoint(x: 420, y: 344), Self.behaviors[6])
        XCTAssertEqual(outgoing.frame.origin, NSPoint(x: 420, y: 344), Self.behaviors[6])
        XCTAssertNil(outgoing.layer?.animation(forKey: "position"), Self.behaviors[6])
        host.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: 200, y: 100), in: window))
        host.mouseUp(with: mouse(.leftMouseUp, at: NSPoint(x: 200, y: 100), in: window))
        XCTAssertEqual(events.snaps, ["topLeft"], Self.behaviors[6])
        XCTAssertEqual(events.swaps, [], Self.behaviors[6])
        loomView.updateNow()
        XCTAssertEqual(try rect(loomView, "video_v2").origin, NSPoint(x: 10, y: 10), Self.behaviors[6])
        XCTAssertEqual(loomView.element(withId: "video_v2")?.style.animation ?? 0, PeerCallVideoLoomLibrary.snapDuration, accuracy: 0.0001, Self.behaviors[6])

        let pip = NSPoint(x: 105, y: 63)
        host.mouseDown(with: mouse(.leftMouseDown, at: pip, in: window))
        host.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: 500, y: 400), in: window))
        host.mouseUp(with: mouse(.leftMouseUp, at: NSPoint(x: 500, y: 400), in: window))
        XCTAssertEqual(events.snaps, ["topLeft", "bottomRight"], Self.behaviors[6])
        loomView.updateNow()
        XCTAssertEqual(try rect(loomView, "video_v2").origin, NSPoint(x: 520, y: 444), Self.behaviors[6])
    }

    func testATinyPressMoveReleaseReSnapsInsteadOfSwapping() throws {
        let events = Events()
        let (host, loomView, window) = try makeHost(events)
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        host.update(duration: 0, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        XCTAssertEqual(loomView.dragThreshold, 0, Self.behaviors[11])
        let pip = NSPoint(x: 615, y: 497)
        host.mouseDown(with: mouse(.leftMouseDown, at: pip, in: window))
        host.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: 616, y: 497), in: window))
        host.mouseUp(with: mouse(.leftMouseUp, at: NSPoint(x: 616, y: 497), in: window))
        XCTAssertEqual(events.swaps, [], Self.behaviors[11])
        XCTAssertEqual(events.snaps, ["bottomRight"], Self.behaviors[11])
        loomView.updateNow()
        XCTAssertEqual(try rect(loomView, "video_v2").origin, NSPoint(x: 520, y: 444), Self.behaviors[11])

        host.mouseDown(with: mouse(.leftMouseDown, at: pip, in: window))
        host.mouseUp(with: mouse(.leftMouseUp, at: pip, in: window))
        XCTAssertEqual(events.swaps, [false], Self.behaviors[4])
        XCTAssertEqual(events.snaps, ["bottomRight"], Self.behaviors[11])
    }

    func testDragReturningToThePressPointSwapsOnceWithoutSnapping() throws {
        let events = Events()
        let (host, loomView, window) = try makeHost(events)
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        host.update(duration: 0, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        let press = NSPoint(x: 615, y: 497)
        let away = NSPoint(x: 515, y: 397)
        let originalFrame = outgoing.frame

        host.mouseDown(with: mouse(.leftMouseDown, at: press, in: window))
        host.mouseDragged(with: mouse(.leftMouseDragged, at: away, in: window))
        XCTAssertEqual(outgoing.frame, originalFrame.offsetBy(dx: -100, dy: -100))
        host.mouseDragged(with: mouse(.leftMouseDragged, at: press, in: window))
        XCTAssertEqual(outgoing.frame, originalFrame)
        XCTAssertTrue(events.swaps.isEmpty)
        XCTAssertTrue(events.snaps.isEmpty)

        host.mouseUp(with: mouse(.leftMouseUp, at: press, in: window))
        loomView.updateNow()
        XCTAssertEqual(events.swaps, [false])
        XCTAssertTrue(events.snaps.isEmpty)
    }

    func testDisplacedReleaseWithoutADragEventSnapsWithoutSwapping() throws {
        let events = Events()
        let (host, loomView, window) = try makeHost(events)
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        host.update(duration: 0, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        let press = NSPoint(x: 615, y: 497)
        let release = NSPoint(x: 616, y: 497)
        let originalFrame = outgoing.frame

        host.mouseDown(with: mouse(.leftMouseDown, at: press, in: window))
        host.mouseUp(with: mouse(.leftMouseUp, at: release, in: window))
        loomView.updateNow()
        XCTAssertTrue(events.swaps.isEmpty)
        XCTAssertEqual(events.snaps, ["bottomRight"])
        XCTAssertEqual(outgoing.frame, originalFrame)
    }

    func testAVideoThatLeavesMidDragDoesNotStrandTheNextOne() throws {
        let events = Events()
        let (host, loomView, window) = try makeHost(events)
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        host.update(duration: 0, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        host.mouseDown(with: mouse(.leftMouseDown, at: NSPoint(x: 615, y: 497), in: window))
        host.mouseDragged(with: mouse(.leftMouseDragged, at: NSPoint(x: 300, y: 200), in: window))
        host.update(duration: 0.2, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: nil)
        loomView.updateNow()
        let next = video(1280, 720)
        host.update(duration: 0.2, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: next, isIncoming: false))
        loomView.updateNow()
        XCTAssertEqual(try rect(loomView, "video_v3").origin, NSPoint(x: 520, y: 444), Self.behaviors[6])
    }

    func testResizeMovesAtOnce() throws {
        let events = Events()
        let (host, loomView, _) = try makeHost(events)
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        host.update(duration: 0.2, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 640)
        host.update(duration: 0, corner: "bottomRight", large: .init(view: incoming, isIncoming: true), small: .init(view: outgoing, isIncoming: false))
        loomView.updateNow()
        XCTAssertEqual(incoming.frame, NSRect(x: 0, y: 0, width: 900, height: 640), Self.behaviors[7])
        XCTAssertEqual(outgoing.frame.origin, NSPoint(x: 900 - 190 - 10, y: 640 - 106 - 10), Self.behaviors[7])
        XCTAssertNil(incoming.layer?.animation(forKey: "position"), Self.behaviors[7])
    }

    private func screen(conference: Bool = false, incoming: CallVideoView?, outgoing: CallVideoView?, swaps: @escaping (Bool) -> Void = { _ in }) -> (PeerCallScreenView, NSWindow) {
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 720, 560), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let view = PeerCallScreenView(frame: NSMakeRect(0, 0, 720, 560))
        window.contentView = view
        let external = makeExternal(.active(startTime: startedSecondsAgo(5), reception: 4, emoji: ""), conferenceReference: conference ? conferenceMessageId : nil)
        let state = peerCallState(makeState(external, peer: makeUser(firstName: "Alice"), accountPeer: makeUser(id: 2, firstName: "Me")), applying: external, actions: [])
        let arguments = Arguments(toggleSecretKey: {}, openSettings: {}, addMembers: {})
        let environment = self.environment
        arguments.loomEnvironment = { environment }
        arguments.swapVideo = swaps
        var videos = PeerCallVideoViewState()
        videos.incomingView = incoming
        videos.outgoingView = outgoing
        view.updateState(state, videoViewState: videos, arguments: arguments, transition: .immediate)
        view.updateLayout(size: view.frame.size, transition: .immediate)
        return (view, window)
    }

    func testScreenHostsTheVideosInOneLoomViewUnderTheChrome() throws {
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        var swaps: [Bool] = []
        let (view, _) = screen(incoming: incoming, outgoing: outgoing, swaps: { swaps.append($0) })
        XCTAssertEqual(view.subviews.count, 1, Self.behaviors[3])
        let host = try XCTUnwrap(view.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first)
        XCTAssertTrue(view.subviews.filter { $0 is CallVideoView || $0 is NSVisualEffectView }.isEmpty, Self.behaviors[3])
        let loomView = try XCTUnwrap(host.loomView)
        loomView.updateNow()
        XCTAssertEqual(hosted(loomView).map(ObjectIdentifier.init), [ObjectIdentifier(incoming), ObjectIdentifier(outgoing)], Self.behaviors[3])
        XCTAssertEqual(outgoing.frame, NSRect(x: 520, y: 444, width: 190, height: 106), Self.behaviors[0])
        XCTAssertNotNil(loomView.element(withId: "videoBackdrop"), Self.behaviors[2])
        let subviews = loomView.subviews
        let lastVideo = try XCTUnwrap(subviews.lastIndex { $0 is CallVideoView })
        let raised = try XCTUnwrap(subviews.firstIndex { String(describing: type(of: $0)).contains("Raised") }, Self.behaviors[12])
        XCTAssertGreaterThan(raised, lastVideo, Self.behaviors[12])
        XCTAssertNotNil(loomView.element(withId: "callChrome"), Self.behaviors[12])
        let window = try XCTUnwrap(view.window)
        host.mouseDown(with: mouse(.leftMouseDown, at: NSPoint(x: 615, y: 497), in: window))
        host.mouseUp(with: mouse(.leftMouseUp, at: NSPoint(x: 615, y: 497), in: window))
        XCTAssertEqual(swaps, [false], Self.behaviors[4])
    }

    func testCaptionsSteerClearOfThePictureInPicture() throws {
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        let (view, _) = screen(incoming: incoming, outgoing: outgoing)
        view.setCaptions([PeerCallCaption(id: 1, speaker: 1, name: "Alice", text: "this is a rather long caption that has to wrap around the picture in picture preview")])
        let loomView = try XCTUnwrap(view.loomSurface?.loomView)
        loomView.updateNow()
        let caption = loomView.rect(of: try XCTUnwrap(loomView.element(withId: "callCaptions"), Self.behaviors[13]))
        let preview = try rect(loomView, "video_v2")
        XCTAssertFalse(caption.isEmpty, Self.behaviors[13])
        XCTAssertTrue(caption.intersection(preview.insetBy(dx: -10, dy: -10)).isEmpty, Self.behaviors[13])
        XCTAssertLessThanOrEqual(caption.maxX, 720 - 18, Self.behaviors[13])
        XCTAssertGreaterThanOrEqual(caption.minX, 18, Self.behaviors[13])
    }

    func testCaptionsShowTheNewestRowWithAnAvatarWhenTheBandIsTight() throws {
        let (view, _) = screen(incoming: nil, outgoing: nil)
        view.setCaptions([
            PeerCallCaption(id: 1, speaker: 1, name: "Alice", text: "first"),
            PeerCallCaption(id: 2, speaker: 0, name: "You", text: "second")
        ])
        let loomView = try XCTUnwrap(view.loomSurface?.loomView)
        loomView.updateNow()
        XCTAssertNotNil(loomView.element(withId: "callCaption_2"))
        XCTAssertNil(loomView.element(withId: "callCaption_1"))
        XCTAssertNotNil(loomView.element(withId: "captionAvatar_2"))
    }

    func testConferenceStartsTopRight() throws {
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        let (view, _) = screen(conference: true, incoming: incoming, outgoing: outgoing)
        let loomView = try XCTUnwrap(view.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first?.loomView)
        loomView.updateNow()
        XCTAssertEqual(outgoing.frame.origin, NSPoint(x: 520, y: 10), Self.behaviors[1])
    }

    func testAVideoWithoutMetricsIsNotShown() throws {
        let incoming = CallVideoView(frame: .zero)
        let outgoing = video(1280, 720)
        let (view, _) = screen(incoming: incoming, outgoing: outgoing)
        let loomView = try XCTUnwrap(view.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first?.loomView)
        loomView.updateNow()
        XCTAssertEqual(hosted(loomView).map(ObjectIdentifier.init), [ObjectIdentifier(outgoing)], Self.behaviors[8])
        XCTAssertNil(loomView.element(withId: "videoBackdrop"), Self.behaviors[8])
    }

    func testScreenResizeAndWindowVisibilityUpdateLoomHostedVideos() throws {
        let incoming = video(1280, 720)
        let outgoing = video(1280, 720)
        let (view, _) = screen(incoming: incoming, outgoing: outgoing)
        let host = try XCTUnwrap(view.subviews.compactMap { $0 as? PeerCallSurfaceHost }.first)
        let loomView = try XCTUnwrap(host.loomView)
        loomView.updateNow()

        view.frame = NSRect(x: 0, y: 0, width: 920, height: 660)
        view.layout()
        loomView.updateNow()
        XCTAssertEqual(host.frame, NSRect(x: 0, y: 0, width: 920, height: 660), Self.behaviors[9])
        XCTAssertEqual(incoming.frame, NSRect(x: 0, y: 0, width: 920, height: 660), Self.behaviors[9])
        XCTAssertEqual(outgoing.frame, NSRect(x: 920 - 190 - 10, y: 660 - 106 - 10, width: 190, height: 106), Self.behaviors[9])

        view.setWindowVisible(false)
        XCTAssertTrue(incoming.isPaused, Self.behaviors[9])
        XCTAssertTrue(outgoing.isPaused, Self.behaviors[9])
        view.setWindowVisible(true)
        XCTAssertFalse(incoming.isPaused, Self.behaviors[9])
        XCTAssertFalse(outgoing.isPaused, Self.behaviors[9])
    }
}
