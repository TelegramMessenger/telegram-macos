import AppKit
import XCTest
@testable import LoomCore
import LoomCoreAnimation
import LoomGeometry
@testable import LoomUI

final class FireTimerTests: XCTestCase {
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
