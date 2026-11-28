import Cocoa
import WebKit
import XCTest
import TGUIKit
import ColorPalette
import InAppSettings
import TelegramTheme
@testable import LockdownMode
@testable import InstantPageUI

final class InstantPageWebEmbedLockdownTests: XCTestCase {
    func testNeverExplainsTheBlockWithoutCreatingAWebView() {
        _ = NSApplication.shared
        let image = NSImage(size: NSMakeSize(16, 16), flipped: false, drawingHandler: { _ in true })
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in image }, icons: { generateIcons(from: $0, bubbled: $1) }, sendingFrame: { generateSendingFrame($0) }, clockMinImage: { generateClockMinImage($0) }, chatGroupToggleSelected: { generateChatGroupToggleSelected(foregroundColor: $0, backgroundColor: $1) }, chatGroupToggleUnselected: { generateChatGroupToggleUnselected(foregroundColor: $0, backgroundColor: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }, liveStreamBadgeColor: { .systemRed }))
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false)
        telegramUpdateTheme(presentation, window: nil, animated: false)
        let suite = "InstantPageWebEmbedLockdownTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = .standard
        }
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.never, for: .webEmbeds)
        let view = InstantPageWebEmbedView(frame: NSMakeRect(0, 0, 320, 180), url: "https://example.com", html: nil, enableScrolling: true, updateWebEmbedHeight: { _ in })
        view.frame = NSMakeRect(0, 0, 320, 180)
        view.layout()
        XCTAssertFalse(view.subviews.contains { $0 is WKWebView })
        XCTAssertTrue(view.subviews.contains { ($0 as? NSTextField)?.stringValue.isEmpty == false })
        let text = view.subviews.compactMap { $0 as? NSTextField }.first
        XCTAssertEqual(text?.accessibilityRole(), .staticText)
        XCTAssertEqual(text?.accessibilityLabel(), text?.stringValue)
    }
}
