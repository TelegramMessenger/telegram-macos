import Foundation
@testable import PlatformServices
import XCTest

final class PlatformSystemColorTests: XCTestCase {
    private final class Desktop: PlatformAppearanceSource, PlatformAccentSource {
        var effectiveAppearance = PlatformAppearance.light
        var platformAccentColor: PlatformDeviceRGBA?
        func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private let mac: [(PlatformSystemColor, [Double], [Double])] = [
        (.red, [1, 0.2196, 0.2353, 1], [1, 0.2588, 0.2706, 1]),
        (.orange, [1, 0.5529, 0.1569, 1], [1, 0.5725, 0.1882, 1]),
        (.yellow, [1, 0.8, 0, 1], [1, 0.8392, 0, 1]),
        (.green, [0.2039, 0.7804, 0.349, 1], [0.1882, 0.8196, 0.3451, 1]),
        (.teal, [0, 0.7647, 0.8157, 1], [0, 0.8235, 0.8784, 1]),
        (.blue, [0, 0.5333, 1, 1], [0, 0.5686, 1, 1]),
        (.gray, [0.5569, 0.5569, 0.5765, 1], [0.5961, 0.5961, 0.6157, 1]),
        (.label, [0, 0, 0, 0.8471], [1, 1, 1, 0.8471]),
        (.secondaryLabel, [0, 0, 0, 0.498], [1, 1, 1, 0.549]),
        (.placeholder, [0, 0, 0, 0.498], [1, 1, 1, 0.549]),
        (.link, [0, 0.4078, 0.8549, 1], [0.2549, 0.6118, 1, 1]),
        (.textBackground, [1, 1, 1, 1], [0.1176, 0.1176, 0.1176, 1]),
        (.selection, [0.702, 0.8431, 1, 1], [0.2471, 0.3882, 0.5451, 1]),
        (.inactiveSelection, [0.8627, 0.8627, 0.8627, 1], [0.2745, 0.2745, 0.2745, 1]),
    ]

    private func assert(_ color: PlatformColor, _ expected: [Double], accuracy: Double = 0.0001, _ message: String, line: UInt = #line) {
        XCTAssertEqual(color.components.count, expected.count, message, line: line)
        for (found, wanted) in zip(color.components, expected) { XCTAssertEqual(Double(found), wanted, accuracy: accuracy, message, line: line) }
    }

    func testEveryNameHasTheColourTheMacAnswersInLightAndDark() {
        let application = Platform.headless().application
        XCTAssertEqual(mac.map(\.0), PlatformSystemColor.allCases)
        for (name, light, dark) in mac {
            assert(application.systemColor(name, appearance: .light), light, "\(name) light")
            assert(application.systemColor(name, appearance: .dark), dark, "\(name) dark")
        }
    }

    func testNoAppearanceMeansTheOneOfTheDesktop() {
        let desktop = Desktop()
        let application = Platform.headless(appearance: desktop).application
        desktop.effectiveAppearance = .dark
        assert(application.systemColor(.textBackground, appearance: nil), [0.1176, 0.1176, 0.1176, 1], "dark")
        desktop.effectiveAppearance = .light
        assert(application.systemColor(.textBackground, appearance: nil), [1, 1, 1, 1], "light")
    }

    func testTheSelectionAndTheAccentFollowTheDesktopsAccentAndNothingElseDoes() throws {
        let desktop = Desktop()
        let application = Platform.headless(appearance: desktop).application
        XCTAssertNil(application.accentColor)
        desktop.platformAccentColor = (0, 122.0 / 255, 1, 1)
        assert(application.systemColor(.selection, appearance: .light), [0.702, 0.8431, 1, 1], accuracy: 0.004, "the Mac's blue, light")
        assert(application.systemColor(.selection, appearance: .dark), [0.2471, 0.3882, 0.5451, 1], accuracy: 0.004, "the Mac's blue, dark")
        desktop.platformAccentColor = (1, 0, 0, 1)
        XCTAssertEqual(try XCTUnwrap(application.accentColor).red, 1)
        assert(application.systemColor(.selection, appearance: .light), [1, 0.702, 0.702, 1], accuracy: 0.004, "red, light")
        for (name, light, _) in mac where name != .selection {
            assert(application.systemColor(name, appearance: .light), light, "\(name)")
        }
    }

    func testAPlatformUnderAnotherOneTakesTheAccentOfTheCurrentOne() {
        let before = Platform.current
        defer { Platform.install(before) }
        let under = Platform.headless().application
        let desktop = Desktop()
        desktop.platformAccentColor = (1, 0, 0, 1)
        Platform.install(Platform.headless(appearance: desktop))
        assert(under.systemColor(.selection, appearance: .light), [1, 0.702, 0.702, 1], accuracy: 0.004, "red under")
    }
}
