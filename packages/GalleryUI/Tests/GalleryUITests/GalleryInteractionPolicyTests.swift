#if os(macOS)
import AppKit
#endif
import LoomCore
import LoomSignalBridge
import LoomTelegram
import LoomUI
import InputDataUI
import MediaPlayerCore
import PlatformServices
import UITestSupport
import XCTest
@testable import GalleryUI

final class GalleryInteractionPolicyTests: XCTestCase {
    private let policy = GalleryInteractionPolicy()
    #if os(macOS)
    func testKeysStayWithTheViewerUntilAnEligibleWindowCompetes() {
        final class CandidateWindow: NSWindow {
            var shown = true, keyable = true
            override var isVisible: Bool { shown }
            override var canBecomeKey: Bool { keyable }
        }
        func candidate(_ level: NSWindow.Level = .screenSaver, shown: Bool = true, keyable: Bool = true) -> CandidateWindow {
            _ = NSApplication.shared
            let window = CandidateWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: false)
            (window.level, window.shown, window.keyable, window.isReleasedWhenClosed) = (level, shown, keyable, false)
            return window
        }
        let viewer = candidate()
        let ineligible = [candidate(shown: false), candidate(keyable: false), candidate(.popUpMenu)]
        XCTAssertNil(Platform.current.application.competingWindow(excluding: viewer))
        XCTAssertTrue(GalleryViewer.keyOwner(for: viewer) === viewer)
        let rivals = [candidate(), candidate()]
        let ordered = NSApp.windows.filter { window in rivals.contains { $0 === window } }
        XCTAssertEqual(ordered.count, 2)
        XCTAssertTrue(GalleryViewer.keyOwner(for: viewer) === ordered[0])
        (ordered[0] as? CandidateWindow)?.shown = false
        XCTAssertTrue(GalleryViewer.keyOwner(for: viewer) === ordered[1])
        viewer.shown = false
        viewer.close()
        XCTAssertTrue(GalleryViewer.keyOwner(for: viewer) === ordered[1])
        (ordered[1] as? CandidateWindow)?.keyable = false
        XCTAssertTrue(GalleryViewer.keyOwner(for: viewer) === viewer)
        withExtendedLifetime(ineligible) {}
    }
    func testTheFloatingWindowStaysUnderThePointer() throws {
        for rightToLeft in [false, true] {
            let window = try XCTUnwrap(TestWindow.make(CGSize(width: 250, height: 140)) as? PointerWindow), playback = GalleryVideoPlayback(context: TestAccountContext())
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = LoomTelegramLibraries.registry()
            context.libraries.implementAction("ui.publish") { arguments, _ in playback.perform(arguments[0]) }
            let film = LoomView(document: try LoomScreenSource.bundled(id: "gallery.video", bundle: .module).bundledDocument(), context: context, initialState: ["controlsHidden": false], frame: CGRect(origin: .zero, size: window.frame.size), trust: .app)
            window.contentView?.addSubview(film)
            playback.attach(film)
            playback.setPipMode(true)
            func mouse(_ kind: PlatformEventKind, _ x: CGFloat, _ y: CGFloat) {
                window.pointer = window.convertPoint(fromScreen: CGPoint(x: x + 60, y: y + 50))
                film.deliver(window.mouseEvent(kind, at: window.pointer))
            }
            film.userInterfaceLayoutDirection = rightToLeft ? .rightToLeft : .leftToRight
            film.updateNow()
            mouse(.mouseDown, 0, 0)
            for (x, y) in [(-40, -20), (-160, -110), (-300, -200)] as [(CGFloat, CGFloat)] {
                mouse(.mouseDragged, x, y)
                XCTAssertEqual(window.frame.origin, CGPoint(x: x, y: y), "right to left: \(rightToLeft)")
            }
            window.setFrameOrigin(.zero)
            mouse(.mouseUp, -300, -200)
            XCTAssertEqual(window.frame.origin, .zero)
        }
    }
    #else
    private lazy var window = PortableWindow(size: CGSize(width: 400, height: 300))
    private func press(_ code: UInt16) throws -> KeyHandlerResult? {
        let event = DesktopInputEvent(typeMask: PlatformEventKind.keyDown.mask, kind: .keyDown, hostWindow: window, characters: "", charactersIgnoringModifiers: "", keyPress: code, location: .zero)
        return window.router.key(try XCTUnwrap(event.loomEvent), isKeyWindow: { true })
    }
    func testTheMouseBackButtonLeavesTheViewerAsEscapeDoes() throws {
        var left = 0
        window.setGalleryKeyHandler({ _ in left += 1; return .invoked }, with: self, for: .Escape)
        for (index, code) in [UInt16(53), LoomKeyNames.pointerBack].enumerated() {
            XCTAssertEqual(try press(code), .invoked)
            XCTAssertEqual(left, index + 1)
        }
        window.removeAllHandlers(for: self)
        XCTAssertNotEqual(try press(LoomKeyNames.pointerBack), .invoked)
        XCTAssertEqual(left, 2)
    }
    func testOnlyEscapeIsJoinedByTheBackButton() throws {
        var presses = 0
        window.setGalleryKeyHandler({ _ in presses += 1; return .invoked }, with: self, for: .Space)
        window.setGalleryKeyHandler({ _ in presses += 1; return .invoked }, with: self, for: .Escape, modifierFlags: [.command])
        XCTAssertNotEqual(try press(LoomKeyNames.pointerBack), .invoked)
        XCTAssertEqual(presses, 0)
    }
    #endif
    func testGIFQuarterTurnCentersThePlayer() {
        XCTAssertEqual(policy.gifPlayerFrame(size: CGSize(width: 320, height: 180), quarterTurn: true), CGRect(x: 70, y: -70, width: 180, height: 320))
    }
    func testThePhotoClearsTheControlsWhereverTheTopIs() {
        for flipped in [false, true] {
            let pager = LoomLayerSlot(flipped: flipped, interactive: true).view
            pager.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
            let photo = policy.pagerLayout(frame: pager.bounds, in: pager, insets: PlatformEdgeInsets(top: 0, left: 0, bottom: 95, right: 0), item: CGSize(width: 1600, height: 1200)).presentation
            XCTAssertEqual(pager.measuredFromBottom(photo), CGRect(x: 113, y: 95, width: 674, height: 505))
            let badge = policy.liveBadgeOrigin(frame: photo, size: CGSize(width: 60, height: 30), in: pager)
            XCTAssertEqual(pager.measuredFromBottom(CGRect(origin: badge, size: CGSize(width: 60, height: 30))), CGRect(x: 129, y: 560, width: 60, height: 30))
        }
    }
    func testBundledPagerPolicyUsesTheLatestPointerFacts() {
        XCTAssertEqual(policy.decide("pagerClick", 80, 1000, true, false, false, false), "edge")
        XCTAssertEqual(policy.decide("pagerClick", 500, 1000, true, false, false, false), "clearSelection")
        XCTAssertEqual(policy.decide("pagerClick", 500, 1000, false, false, false, false), "dismiss")
    }
    func testHoverIdleAndReopenShareOneDeadline() throws {
        let flow = try GalleryFlow("gallery.video")
        XCTAssertEqual(flow["controlsHidden"], true)
        flow.send("controlsAttached", true)
        flow.advance(0.9)
        flow.send("controlsPointer", ["rootHidden": false, "insideVideo": true])
        XCTAssertEqual(flow.advance(0.9)["controlsHidden"], false)
        flow.pointer = ["insideControls": true]
        XCTAssertEqual(flow.advance(0.2)["controlsHidden"], false)
        flow.pointer = ["insideVideo": true]
        flow.send("controlsPointer")
        XCTAssertEqual(flow.advance(1.1)["controlsHidden"], true)
        XCTAssertEqual(flow.published, ["controlsIdle", "controlsIdle", "hidePreview", "hideCursor"])
        flow.send("controlsReveal")
        XCTAssertEqual(flow.advance(0.9)["controlsHidden"], false)
        flow.send("controlsSuspended")
        XCTAssertEqual(flow.advance(5)["controlsHidden"], false)
    }
    func testReopeningDuringTheFadeIgnoresTheStaleTimeout() throws {
        for reduced in [false, true] {
            let flow = try GalleryFlow("gallery.controls", ["reduceMotion": .bool(reduced)])
            flow.send("controlsChanged", ["chrome": ["fade": 0.2, "idle": 2, "show": 0.2, "hide": 0.4]])
            XCTAssertEqual(flow["phase"], "hidden")
            flow.send("show")
            XCTAssertEqual(flow["phase"], reduced ? "visible" : "entering")
            flow.advance(1)
            flow.send("hide")
            XCTAssertEqual(flow["phase"], reduced ? "hidden" : "exiting")
            flow.advance(0.05)
            flow.send("show")
            XCTAssertEqual(flow.advance(1.5)["phase"], "visible")
            XCTAssertEqual(flow["idle"], false)
            XCTAssertEqual(flow.advance(0.6)["idle"], true)
        }
    }
    func testHiddenVideoControlsSkipClockTicksAndReopenAtTheCurrentTime() throws {
        let playback = GalleryVideoPlayback(context: TestAccountContext())
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        let film = LoomView(document: try LoomScreenSource.bundled(id: "gallery.video", bundle: .module).bundledDocument(), context: context, initialState: ["controlsHidden": true], frame: CGRect(x: 0, y: 0, width: 640, height: 360), trust: .app)
        playback.attach(film)
        func time() -> Double? { if case let .record(data)? = film.runtime.value(of: "data") { data["timestamp"]?.asDouble } else { nil } }
        func sample(_ t: Double, _ state: MediaPlayerPlaybackStatus = .playing, seek: Int = 0, rate: Double = 1, volume: Float = 1) -> Double? {
            playback.setStatus(MediaPlayerStatus(generationTimestamp: 100 + t, duration: 10, dimensions: .zero, timestamp: t, baseRate: rate, volume: volume, seekId: seek, status: state))
            return time()
        }
        XCTAssertEqual(Set((0..<60).compactMap { sample(Double($0) / 60) }).count, 2)
        playback.send("controlsReveal")
        XCTAssertEqual(time(), 59.0 / 60)
        XCTAssertEqual([sample(1), sample(1.1)], [1, 1.1])
        playback.send("controlsAttached", false)
        XCTAssertEqual([sample(1.2, .paused), sample(1.3, .buffering(initial: false, whilePlaying: true)), sample(1.4), sample(1.5)], [1.2, 1.3, 1.4, 1.5])
        XCTAssertEqual([sample(2, seek: 1), sample(2.1, seek: 1, rate: 2), sample(2.2, seek: 1, rate: 2, volume: 0), sample(0, seek: 1, rate: 2, volume: 0)], [2, 2.1, 2.2, 0])
    }
    func testTheScrubberFollowsPlayerSamplesWithoutJumps() throws {
        let flow = try GalleryFlow("gallery.video")
        func sample(_ state: MediaPlayerPlaybackStatus, _ timestamp: Double, at time: Double, seek: Int = 1, duration: Double = 120) {
            let status = MediaPlayerStatus(generationTimestamp: time, duration: duration, dimensions: .zero, timestamp: timestamp, baseRate: 1, volume: 1, seekId: seek, status: state)
            flow.runtime.handle("playerSample", [PlayerSample(status).loomValue, [:]])
        }
        func offset() -> Double? { if case let .record(clock)? = flow["clock"] { clock["offset"]?.asDouble } else { nil } }
        for tick in 0..<4 { sample(.playing, 60 + Double(tick), at: 1000 + Double(tick) + 0.05 * Double(tick % 2)) }
        XCTAssertEqual(offset(), 60)
        for playing in [false, true] {
            sample(.buffering(initial: false, whilePlaying: playing), 64, at: 1004)
            XCTAssertNil(offset())
            sample(.playing, 64, at: 1005)
            XCTAssertEqual(offset(), 64)
        }
        flow.send("rewindBackward")
        XCTAssertEqual(flow["seekTarget"]?.asDouble, 49)
        sample(.playing, 65, at: 1006)
        XCTAssertNil(offset())
        sample(.playing, 49, at: 1006, seek: 2)
        XCTAssertEqual(offset(), 49)
        flow.advance(2)
        XCTAssertEqual(offset(), 49)
        sample(.playing, 0, at: 1008, seek: 3, duration: 0)
        XCTAssertNil(offset())
        XCTAssertEqual(flow.published, ["seek"])
    }
}

private final class GalleryFlow {
    private var timers: [(due: Double, fire: () -> Void)?] = []
    private var now = 0.0
    private(set) var published: [String] = []
    private(set) var runtime: LoomRustSession!
    var pointer: Value = [:]

    init(_ id: String, _ state: [String: Value] = [:]) throws {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.publish") { [weak self] arguments, _ in
            guard case let .list(command)? = arguments.first, let name = command.first?.asString else { return }
            self?.published.append(name)
            if name == "controlsIdle", let self { self.runtime.handle(name, [self.pointer]) }
        }
        runtime = LoomRustSession(document: try LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument(), initialState: state, libraries: libraries, trust: .app)
        runtime.actionTimerClock = { [weak self] _, seconds, fire in
            guard let self else { return nil }
            let index = self.timers.count
            self.timers.append((self.now + seconds, fire))
            return { [weak self] in self?.timers[index] = nil }
        }
    }

    subscript(_ slot: String) -> Value? { runtime.value(of: slot) }

    func send(_ name: String, _ argument: Value = .null) {
        XCTAssertTrue(runtime.handle(name, [argument]))
        _ = runtime.flush()
    }

    @discardableResult func advance(_ seconds: Double) -> GalleryFlow {
        let end = now + seconds
        while let index = timers.indices.filter({ (timers[$0]?.due ?? .infinity) <= end }).min(by: { timers[$0]!.due < timers[$1]!.due }), let timer = timers[index] {
            timers[index] = nil
            now = timer.due
            timer.fire()
            _ = runtime.flush()
        }
        now = end
        return self
    }
}
