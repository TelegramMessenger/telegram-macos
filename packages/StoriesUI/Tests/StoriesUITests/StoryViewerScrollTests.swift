import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import StoriesUI
import LoomTelegram
import LoomCompiler

final class StoryViewerScrollTests: XCTestCase {
    private final class ScrollTarget: NSView {
        private(set) var phases: [NSEvent.Phase] = []

        override func scrollWheel(with event: NSEvent) {
            phases.append(event.phase)
        }
    }

    func testUnhandledScrollFromViewerChromeReachesTheStage() throws {
        let bounds = NSRect(x: 0, y: 0, width: 800, height: 600)
        let root = StoryViewerModalView(frame: bounds)
        let chrome = NSView(frame: bounds)
        let stage = ScrollTarget(frame: bounds.insetBy(dx: 100, dy: 0))
        root.addSubview(chrome)
        chrome.addSubview(stage)
        root.scrollTarget = stage

        for (phase, delta) in [(Int64(1), Int32(6)), (2, 80), (4, 0)] {
            let scroll = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
            scroll.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            scroll.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            chrome.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: scroll)))
        }

        XCTAssertEqual(stage.phases, [.began, .changed, .ended])
    }

    func testOnlyTheNavigationBandsTakeHitsFromWiderNativeContent() throws {
        let package = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = package.appendingPathComponent("Sources/StoriesUI/Loom/stories.viewer.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        let bounds = NSRect(x: 0, y: 0, width: 900, height: 700)
        let data: LoomRecord = ["viewportWidth": .int(900), "viewportHeight": .int(700), "contentWidth": .int(360)]
        let view = LoomView(document: document, initialState: ["data": .record(data)], frame: bounds, startsSources: false)
        view.updateNow()
        let stage = StoryViewerStageView(frame: bounds.offsetBy(dx: 8, dy: 4))
        let nativeControl = NSButton(frame: NSRect(x: 232, y: 10, width: 420, height: 680))
        stage.addSubview(nativeControl)
        view.addSubview(stage)
        stage.shouldPassThrough = { [weak stage, weak view] point in
            guard let stage, let view else { return false }
            return stage.navigationTakesHit(at: point, in: view)
        }

        let left = NSPoint(x: 250, y: 350)
        let right = NSPoint(x: 650, y: 350)
        XCTAssertTrue(view.hitTest(left) === view)
        XCTAssertTrue(view.hitTest(right) === view)
        for point in [NSPoint(x: 250, y: 40), NSPoint(x: 650, y: 650), NSPoint(x: 450, y: 350)] {
            XCTAssertTrue(view.hitTest(point) === nativeControl)
        }

        for overlay in ["isInputFocused", "hasReactions"] {
            var updated = data
            updated[overlay] = .bool(true)
            view.runtime.set("data", .record(updated))
            view.updateNow()
            XCTAssertTrue(view.hitTest(left) === nativeControl)
            XCTAssertTrue(view.hitTest(right) === nativeControl)
        }
    }
}
