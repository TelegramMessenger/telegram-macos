import AppKit
import XCTest
import LoomCore
import LoomUI
import InputDataUI
@testable import AIAssistantUI

final class AIFloatingSwapRevealTests: XCTestCase {
    private func formerCircle(clicked: NSPoint, bounds: NSRect, forward: Bool) -> (from: CGRect, to: CGRect) {
        let origin = NSPoint(x: min(max(clicked.x, 0), bounds.width), y: min(max(clicked.y, 0), bounds.height))
        let seed: CGFloat = 12
        let reach = [NSPoint(x: 0, y: 0), NSPoint(x: bounds.width, y: 0), NSPoint(x: 0, y: bounds.height), NSPoint(x: bounds.width, y: bounds.height)].map { hypot($0.x - origin.x, $0.y - origin.y) }.max() ?? bounds.width
        let collapsed = CGPath(ellipseIn: NSRect(x: origin.x - seed, y: origin.y - seed, width: seed * 2, height: seed * 2), transform: nil).boundingBox
        let expanded = CGPath(ellipseIn: NSRect(x: origin.x - reach, y: origin.y - reach, width: reach * 2, height: reach * 2), transform: nil).boundingBox
        return forward ? (collapsed, expanded) : (expanded, collapsed)
    }

    private func surface(_ frame: CGRect) -> CALayer {
        let layer = CALayer()
        layer.frame = frame
        return layer
    }

    private func numbers(_ animation: CAAnimation?) -> [Double] {
        return ((animation as? CAKeyframeAnimation)?.values ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
    }

    private func assertEqual(_ a: CGRect, _ b: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.minX, b.minX, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(a.minY, b.minY, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: 1e-6, file: file, line: line)
    }

    func testACutSwapFinishesOnceAndLeavesNoRevealBehind() throws {
        let document = try AIFloatingAssistant.swapSource.bundledDocument()
        let timeline = LoomPlatformView.openPage(document: document, frame: CGRect(x: 0, y: 0, width: 1, height: 1), trust: .app)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 612), styleMask: .borderless, backing: .buffered, defer: true)
        let host = try XCTUnwrap(window.contentView)
        host.wantsLayer = true
        let old = NSView(frame: host.bounds), incoming = NSView(frame: host.bounds)
        [old, incoming].forEach { host.addSubview($0) }
        let reveal: Value = ["x": 90, "y": 500, "width": 380, "height": 612, "forward": true]
        var finished = 0
        XCTAssertTrue(timeline.handle("run", [reveal]))
        XCTAssertTrue(timeline.mirrorKeyframes(of: "ai.swap.back", onto: old, holdsLastFrame: true))
        XCTAssertTrue(timeline.mirrorKeyframes(of: "ai.swap.front", onto: incoming, holdsLastFrame: true, completesWhenCut: true) { finished += 1 })
        XCTAssertNotNil(incoming.layer?.mask)
        CATransaction.flush()
        [old, incoming].forEach { timeline.stopMirroringKeyframes(onto: $0) }
        old.removeFromSuperview()
        CATransaction.flush()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.8))
        XCTAssertEqual(finished, 1)
        for view in [old, incoming] {
            XCTAssertNil(view.layer?.mask)
            XCTAssertTrue(view.layer?.animationKeys()?.isEmpty ?? true)
        }
        XCTAssertEqual(incoming.frame, host.bounds)
    }

    func testTheRevealMasksAndFadesMatchTheFormerPathAndOpacityAnimations() throws {
        let document = try AIFloatingAssistant.swapSource.bundledDocument()
        let timeline = LoomPlatformView.openPage(document: document, frame: CGRect(x: 0, y: 0, width: 1, height: 1), trust: .app)
        let bounds = NSRect(x: 0, y: 0, width: 380, height: 612)
        for (clicked, forward) in [(NSPoint(x: 300, y: 40), true), (NSPoint(x: 90, y: 500), false), (NSPoint(x: -20, y: 900), true)] {
            let host = surface(bounds)
            let incoming = surface(bounds)
            let old = surface(bounds)
            host.addSublayer(old)
            host.addSublayer(incoming)
            let front = forward ? incoming : old
            let back = forward ? old : incoming
            let reveal: Value = .record(["x": .double(Double(clicked.x)), "y": .double(Double(clicked.y)), "width": .double(Double(bounds.width)), "height": .double(Double(bounds.height)), "forward": .bool(forward)])
            XCTAssertTrue(timeline.handle("run", [reveal]))
            XCTAssertTrue(timeline.mirrorKeyframes(of: "ai.swap.front", onto: front, holdsLastFrame: true))
            XCTAssertTrue(timeline.mirrorKeyframes(of: "ai.swap.back", onto: back, holdsLastFrame: true))
            let duration = try XCTUnwrap(timeline.element(withId: "ai.swap.front")?.style.keyframes?.duration)
            XCTAssertEqual(duration, forward ? 0.6 : 0.5)
            let curve = (forward ? CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1) : CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)).description
            let circle = formerCircle(clicked: clicked, bounds: bounds, forward: forward)

            let frontMask = try XCTUnwrap(front.mask)
            if #available(macOS 10.15, *) { XCTAssertEqual(frontMask.cornerCurve, .circular) }
            assertEqual(frontMask.frame, circle.to)
            XCTAssertEqual(frontMask.cornerRadius, circle.to.width / 2, accuracy: 1e-6)
            XCTAssertEqual(numbers(frontMask.animation(forKey: "loom.mirror.maskWidth")), [Double(circle.from.width), Double(circle.to.width)], accuracy: 1e-6)
            XCTAssertEqual(numbers(frontMask.animation(forKey: "loom.mirror.maskRadius")), [Double(circle.from.width / 2), Double(circle.to.width / 2)], accuracy: 1e-6)

            let backMask = try XCTUnwrap(back.mask)
            let ring = backMask.borderWidth
            XCTAssertGreaterThan(ring, 0)
            XCTAssertNil(backMask.backgroundColor)
            assertEqual(backMask.frame.insetBy(dx: ring, dy: ring), circle.to)
            XCTAssertEqual(backMask.cornerRadius - ring, circle.to.width / 2, accuracy: 1e-6)
            XCTAssertEqual(numbers(backMask.animation(forKey: "loom.mirror.maskWidth")), [Double(circle.from.width + 2 * ring), Double(circle.to.width + 2 * ring)], accuracy: 1e-6)
            for corner in [CGPoint(x: 0, y: 0), CGPoint(x: bounds.width, y: 0), CGPoint(x: 0, y: bounds.height), CGPoint(x: bounds.width, y: bounds.height)] {
                XCTAssertLessThan(hypot(corner.x - backMask.position.x, corner.y - backMask.position.y), backMask.bounds.width / 2)
            }

            for (view, from, to) in [(front, forward ? 0.7 : 1, forward ? 1 : 0.7), (back, forward ? 1 : 0.5, forward ? 0.5 : 1)] {
                let fade = try XCTUnwrap(view.animation(forKey: "loom.mirror.opacity") as? CAKeyframeAnimation)
                XCTAssertEqual(numbers(fade), [from, to], accuracy: 1e-6)
                XCTAssertEqual(fade.duration, duration, accuracy: 1e-9)
                XCTAssertEqual(fade.timingFunctions?.map(\.description), [curve])
                XCTAssertFalse(fade.isRemovedOnCompletion)
                for key in ["loom.mirror.maskWidth", "loom.mirror.maskHeight", "loom.mirror.maskRadius"] {
                    let track = try XCTUnwrap(view.mask?.animation(forKey: key) as? CAKeyframeAnimation, key)
                    XCTAssertEqual(track.duration, duration, accuracy: 1e-9)
                    XCTAssertEqual(track.timingFunctions?.map(\.description), [curve])
                }
            }

            timeline.stopMirroringKeyframes(onto: incoming)
            timeline.stopMirroringKeyframes(onto: old)
            for view in [incoming, old] {
                XCTAssertNil(view.mask)
                XCTAssertNil(view.animation(forKey: "loom.mirror.opacity"))
            }
        }
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) {
        XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line)
    }
}
