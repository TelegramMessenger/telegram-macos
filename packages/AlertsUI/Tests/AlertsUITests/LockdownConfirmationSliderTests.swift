import AppKit
import ColorPalette
import LoomUI
import TelegramTheme
import TGUIKit
import XCTest
@testable import AlertsUI

final class LockdownConfirmationSliderTests: XCTestCase {
    func testDefaultAndCompatibilityFlagUsePassiveLoomCaption() throws {
        AlertsTestTheme.installIfNeeded()

        let frame = NSRect(x: 0, y: 0, width: 330, height: 46)
        let action = "Delete"
        let sliders = [
            ConfirmationSlider(frame: frame, action: action),
            ConfirmationSlider(frame: frame, action: action, useLoomCaption: false)
        ]
        for slider in sliders {
            let caption = try XCTUnwrap(slider.subviews.first {
                $0.subviews.contains { $0 is LoomView }
            })
            XCTAssertNil(caption.hitTest(NSPoint(x: caption.frame.midX, y: caption.frame.midY)))
            XCTAssertEqual(caption.accessibilityRole(), .staticText)
            XCTAssertFalse(caption.isAccessibilitySelectorAllowed(#selector(NSView.accessibilityPerformPress)))
            XCTAssertEqual(slider.accessibilityRole(), .slider)
            XCTAssertEqual(slider.accessibilityLabel(), action)
            XCTAssertFalse(slider.accessibilityPerformPress())
        }
    }
}

enum AlertsTestTheme {
    static func installIfNeeded() {
        _ = NSApplication.shared
        guard !(presentation is TelegramPresentationTheme) else { return }
        let image = NSImage(size: CGSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        }
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode"] {
            (image.copy() as? NSImage)?.setName(name)
        }
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in image },
            icons: { generateIcons(from: $0, bubbled: $1) },
            chatGroupToggleSelected: { color, _ in image.precomposed(color) },
            chatGroupToggleUnselected: { color, _ in image.precomposed(color) },
            setDefaultTheme: { setDefaultTheme(for: $0) },
            liteMode: { .standart },
            darkAppearance: { theme },
            liveStreamBadgeColor: { .systemRed }
        ))
        let fixture = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init())
        telegramUpdateTheme(fixture, animated: false)
    }
}
