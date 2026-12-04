import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

final class GlassTouchObserverTests: XCTestCase {
    private func makeView(_ size: NSSize) -> NSView {
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        return view
    }

    func testEffectReportsTheTransformItAppliesWithItsSpring() {
        let view = makeView(NSMakeSize(40, 40))
        let effect = GlassTouchEffect(transformView: view)
        var reported: [(CATransform3D, GlassTouchEffect.SpringParameters?)] = []
        effect.onTransform = { reported.append(($0, $1)) }

        effect.setIsTracking(true)
        let down = try? XCTUnwrap(reported.last)
        XCTAssertEqual(down?.0.m11 ?? 0, 1.1, accuracy: 0.0001)
        XCTAssertEqual(down?.0.m22 ?? 0, 1.1, accuracy: 0.0001)
        XCTAssertEqual(down?.1?.stiffness ?? 0, 568, accuracy: 0.0001)
        XCTAssertTrue(CATransform3DEqualToTransform(view.layer!.transform, down!.0))

        effect.setStretchVector(CGPoint(x: 30, y: 0))
        let drag = try? XCTUnwrap(reported.last)
        XCTAssertGreaterThan(drag?.0.m41 ?? 0, 0)
        XCTAssertNil(drag?.1)

        effect.setIsTracking(false)
        let up = try? XCTUnwrap(reported.last)
        XCTAssertTrue(CATransform3DIsIdentity(up!.0))
        XCTAssertEqual(up?.1?.stiffness ?? 0, 460, accuracy: 0.0001)

        effect.setIsTracking(true)
        effect.reset()
        XCTAssertTrue(CATransform3DIsIdentity(reported.last!.0))
        XCTAssertNil(reported.last!.1)
    }

    func testControlForwardsItsObserverAcrossEffectRebuilds() {
        let control = Control(frame: NSMakeRect(0, 0, 40, 40))
        var count = 0
        control.glassTouchObserver = { _, _ in count += 1 }
        control.interactiveGlassView = control
        control.resetGlassTouchTracking()
        XCTAssertEqual(count, 1)
        control.interactiveGlassTransformView = makeView(NSMakeSize(40, 40))
        control.resetGlassTouchTracking()
        XCTAssertEqual(count, 2)
        control.glassTouchObserver = nil
        control.resetGlassTouchTracking()
        XCTAssertEqual(count, 2)
    }
}
