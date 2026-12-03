import AppKit
import TGUIKit
import XCTest
@testable import InlineMediaGrid

final class MediaGridSensitiveCaptionTests: XCTestCase {
    func testCaptionKeepsLegacyGeometryAndAccessibility() {
        UITestBootstrap.install()
        let accessibilityWasEnabled = TGUIKitAccessibility.isEnabled
        TGUIKitAccessibility.isEnabled = true
        defer { TGUIKitAccessibility.isEnabled = accessibilityWasEnabled }

        for title in ["18+", "محتوى حساس ١٨+", "Sensitive content 🫠", "Μια σύντομη γραμμή\nسطر قصير", ""] {
            let text = NSAttributedString.initialize(string: title, color: .white, font: .medium(.text))
            let legacy = TextView(frame: .zero)
            let layout = TextViewLayout(text)
            layout.measure(width: .greatestFiniteMagnitude)
            legacy.update(layout)
            legacy.userInteractionEnabled = false
            legacy.isSelectable = false

            let caption = MediaGridSensitiveCaption(text)
            XCTAssertEqual(caption.frame.size, legacy.frame.size, title)
            XCTAssertEqual(caption.accessibilityLabel(), legacy.accessibilityLabel(), title)
            XCTAssertEqual(caption.accessibilityValue() as? String, legacy.accessibilityValue() as? String, title)
            XCTAssertEqual(caption.accessibilityRole(), legacy.accessibilityRole(), title)
            XCTAssertEqual(caption.isAccessibilityElement(), legacy.isAccessibilityElement(), title)
            XCTAssertFalse(caption.isAccessibilitySelectorAllowed(#selector(NSAccessibilityProtocol.accessibilityPerformPress)), title)
            XCTAssertFalse(caption.accessibilityPerformPress(), title)
        }
    }

    func testCaptionKeepsItsHitTargetWithoutTakingFocus() {
        UITestBootstrap.install()
        let text = NSAttributedString.initialize(string: "18+", color: .white, font: .medium(.text))
        let host = View(frame: NSRect(x: 0, y: 0, width: 120, height: 60))
        let caption = MediaGridSensitiveCaption(text)
        host.addSubview(caption)
        caption.center()

        XCTAssertTrue(host.hitTest(NSPoint(x: caption.frame.midX, y: caption.frame.midY)) === caption)
        XCTAssertNil(caption.hitTest(NSPoint(x: caption.frame.maxX + 1, y: caption.frame.midY)))
        XCTAssertFalse(caption.userInteractionEnabled)
        XCTAssertFalse(caption.acceptsFirstResponder)
    }
}
