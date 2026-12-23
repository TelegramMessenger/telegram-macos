import Foundation
import XCTest
import PlatformServices
import CallVideoLayer

final class CallWindowTransitionTests: XCTestCase {
    func testGeometryFitsAndLocalCoordinates() {
        XCTAssertTrue(CallWindowGeometry.fits(CGSize(width: 200, height: 120)))
        XCTAssertTrue(CallWindowGeometry.fits(CGSize(width: 36, height: 36)))
        XCTAssertFalse(CallWindowGeometry.fits(CGSize(width: 201, height: 120)))
        XCTAssertFalse(CallWindowGeometry.fits(CGSize(width: 200, height: 121)))

        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let primaryRect = CGRect(x: 120, y: 200, width: 400, height: 300)
        XCTAssertEqual(CallWindowGeometry.local(primaryRect, in: primary), [120, 400, 400, 300])

        let secondary = CGRect(x: -1920, y: -120, width: 1920, height: 1080)
        let secondaryRect = CGRect(x: -1800, y: 180, width: 320, height: 240)
        XCTAssertEqual(CallWindowGeometry.local(secondaryRect, in: secondary), [120, 540, 320, 240])
    }

    func testHexFormattingForDayNightAndClampedColors() {
        let day = PlatformColor(red: 1, green: 1, blue: 1, alpha: 1)
        let night = PlatformColor(red: 28.0 / 255.0, green: 28.0 / 255.0, blue: 30.0 / 255.0, alpha: 1)
        let translucent = PlatformColor(red: 0, green: 0.5, blue: 1, alpha: 0.5)
        let clamped = PlatformColor(red: -0.25, green: 1.5, blue: 0.2, alpha: 2.0)

        XCTAssertEqual(CallWindowTransition.hex(day), "#ffffffff")
        XCTAssertEqual(CallWindowTransition.hex(night), "#1c1c1eff")
        XCTAssertEqual(CallWindowTransition.hex(translucent), "#0080ff80")
        XCTAssertEqual(CallWindowTransition.hex(clamped), "#00ff33ff")
    }

    func testMakeStateOpeningAndClosing() {
        let screen = CGRect(x: -1600, y: -200, width: 1600, height: 900)
        let source = CGRect(x: -1500, y: 200, width: 80, height: 40)
        let target = CGRect(x: -1200, y: 100, width: 640, height: 480)
        let dayBackground = PlatformColor(red: 1, green: 1, blue: 1, alpha: 1)
        let nightBackground = PlatformColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1)

        let openingWithSource = CallWindowTransition.makeState(
            opening: true,
            source: source,
            target: target,
            screenFrame: screen,
            radius: 16,
            background: dayBackground,
            hasSnapshot: true
        )
        XCTAssertEqual(openingWithSource, CallWindowTransitionState(
            opening: true,
            source: CGRect(x: 100, y: 460, width: 80, height: 40),
            target: CGRect(x: 400, y: 120, width: 640, height: 480),
            radius: 16,
            background: "#ffffffff",
            hasSnapshot: true
        ))

        let openingWithoutSource = CallWindowTransition.makeState(
            opening: true,
            source: nil,
            target: target,
            screenFrame: screen,
            radius: 10,
            background: nightBackground,
            hasSnapshot: false
        )
        XCTAssertNil(openingWithoutSource.source)
        XCTAssertEqual(openingWithoutSource.target, CGRect(x: 400, y: 120, width: 640, height: 480))
        XCTAssertEqual(openingWithoutSource.background, "#1a1a1fff")
        XCTAssertFalse(openingWithoutSource.hasSnapshot)

        let closing = CallWindowTransition.makeState(
            opening: false,
            source: source,
            target: target,
            screenFrame: screen,
            radius: CallWindowTransition.windowCornerRadius,
            background: nightBackground,
            hasSnapshot: false
        )
        XCTAssertFalse(closing.opening)
        XCTAssertEqual(closing.source, CGRect(x: 100, y: 460, width: 80, height: 40))
        XCTAssertEqual(closing.radius, CallWindowTransition.windowCornerRadius)
        XCTAssertNotEqual(openingWithSource, closing)
    }

    func testCallVideoViewportGravity() throws {
        let fit = try XCTUnwrap(CallVideoViewport(width: 320, height: 180, gravity: .aspectFit))
        let fill = try XCTUnwrap(CallVideoViewport(width: 320, height: 180, gravity: .aspectFill))
        XCTAssertEqual(fit.gravity, .aspectFit)
        XCTAssertEqual(fill.gravity, .aspectFill)
        XCTAssertNotEqual(fit, fill)
        XCTAssertNil(CallVideoViewport(width: 0, height: 180, gravity: .aspectFit))
    }
}
