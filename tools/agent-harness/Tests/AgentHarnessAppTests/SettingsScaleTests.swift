import AppKit
import XCTest
import TGUIKit
@testable import AgentHarnessApp

@MainActor
final class SettingsScaleTests: XCTestCase {
    private var saved: CGFloat = 2

    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        saved = System.backingScale
    }

    override func tearDown() {
        System.updateScaleFactor(saved)
        SettingsTheme.updateScale(saved == 2 ? 1 : 2)
        SettingsTheme.updateScale(saved)
        super.tearDown()
    }

    private func images(in view: NSView) -> [(ImageView, CGImage)] {
        var found: [(ImageView, CGImage)] = []
        for child in view.subviews {
            if let image = child as? ImageView, let picture = image.image {
                found.append((image, picture))
            }
            found += images(in: child)
        }
        return found
    }

    func testAOneXScreenGetsOneXIconsThatAreDrawnAtTheirSize() throws {
        XCTAssertTrue(SettingsTheme.updateScale(2) || System.backingScale == 2)
        let retina = try XCTUnwrap(SettingsTheme.icon("mic.fill", .systemBlue))
        XCTAssertEqual(CGFloat(retina.width), SettingsTheme.iconSize * 2)
        XCTAssertTrue(SettingsTheme.updateScale(1))
        XCTAssertFalse(SettingsTheme.updateScale(1))
        XCTAssertFalse(SettingsTheme.updateScale(nil))
        XCTAssertFalse(SettingsTheme.updateScale(0.5))
        XCTAssertEqual(System.backingScale, 1)
        let plain = try XCTUnwrap(SettingsTheme.icon("mic.fill", .systemBlue))
        XCTAssertEqual(CGFloat(plain.width), SettingsTheme.iconSize, "the icon cache is cleared when the scale changes")
        XCTAssertEqual(plain.backingSize, NSMakeSize(SettingsTheme.iconSize, SettingsTheme.iconSize))
        let menu = SettingsMenuButton("Hold or double-tap", glass: true) { _ in }
        let google = SettingsGoogleButton(enabled: true) {}
        for view in [menu, google] as [NSView] {
            for (image, picture) in images(in: view) {
                XCTAssertLessThanOrEqual(CGFloat(picture.width), image.frame.width + 0.5, "\(type(of: view)) draws its \(picture.width) px image in a \(image.frame.width) pt view")
                XCTAssertLessThanOrEqual(CGFloat(picture.height), image.frame.height + 0.5, "\(type(of: view))")
            }
        }
        let field = SettingsSearchField(frame: NSMakeRect(0, 0, 220, SettingsSearchField.height))
        field.update(placeholder: "Search", text: "", fill: nil, change: { _ in })
        field.layoutSubtreeIfNeeded()
        let search = try XCTUnwrap(images(in: field).first { $0.0.frame.width < 20 })
        XCTAssertEqual(CGFloat(search.1.width), search.0.frame.width, accuracy: 0.5, "the magnifier is drawn 1:1, not squeezed from a 2x image")
        XCTAssertEqual(search.0.frame.minX, search.0.frame.minX.rounded(), "and sits on a whole pixel")
    }
}
