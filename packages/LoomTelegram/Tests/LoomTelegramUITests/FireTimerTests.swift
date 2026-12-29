import AppKit
import XCTest
@testable import LoomCore
import LoomCoreAnimation
import LoomGeometry
@testable import LoomUI

final class FireTimerTests: XCTestCase {
    func testGeometryAndHeadAngleMatchTheLegacyControl() {
        XCTAssertEqual(FireTimerGeometry.make(CGSize(width: 250, height: 250), lineWidth: 4).radius, 120)
        XCTAssertEqual(FireTimerTiming.longitude(0), -.pi / 3, accuracy: 0.0001, "tangent into the gap turned 30 degrees, legacy's -40...+99 fan")
    }

    func testLegacyParticleUsesQuadraticFadeAndLegacyVelocityAndLifetime() throws {
        var sparks = LoomFireTimerSparksSimulation()
        let head = LoomPoint(x: 10, y: 10)
        let random: (UInt32) -> UInt32 = { $0 == 140 ? 40 : 60 }
        sparks.advance(time: 1000, head: head, angle: 0, random: random, speedRandom: { 0 })
        let first = try XCTUnwrap(sparks.particles.first)
        XCTAssertEqual(first.position, head)
        XCTAssertEqual(first.velocity.x, 0, accuracy: 0.0001)
        XCTAssertEqual(first.velocity.y, -6, accuracy: 0.0001)
        XCTAssertEqual(first.lifetime, 1)
        XCTAssertEqual(first.opacity(at: 1000.25), 0.5625)
        XCTAssertEqual(first.opacity(at: 1000.5), 0.25)

        sparks.advance(time: 1000.05, head: head, angle: 0, random: random, speedRandom: { UInt32.max })
        XCTAssertEqual(sparks.particles.first?.position.y ?? 0, 9.7, accuracy: 0.0001)
        XCTAssertEqual(sparks.particles.last?.velocity.y ?? 0, -7.2, accuracy: 0.0001)

        sparks.advance(time: 1001.01, head: head, angle: 0, random: random, speedRandom: { 0 })
        XCTAssertFalse(sparks.particles.contains { $0.birth == first.birth })
    }

    func testColorShadesMatchTGUIKitDarkerAndLighter() {
        let theme = LoomTheme.light
        let red = NSColor(cgColor: theme.colors["red"]!)!.usingColorSpace(.deviceRGB)!
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        red.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        XCTAssertEqual(theme.colorOrNil(.token("red.darker")), NSColor(hue: h, saturation: s, brightness: b * 0.85, alpha: a).cgColor)
        XCTAssertEqual(theme.colorOrNil(.token("red.lighter")), NSColor(hue: h, saturation: s, brightness: b * 1.15, alpha: a).cgColor)
        XCTAssertNil(theme.colorOrNil(.token("nope.darker")))
        XCTAssertNil(theme.colorOrNil(.token("red.dark")))
    }
}
