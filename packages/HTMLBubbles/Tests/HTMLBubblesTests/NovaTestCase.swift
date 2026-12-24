import Cocoa
import ColorPalette
import PlatformServices; import LoomUI
import TelegramCore
import TelegramTheme
import XCTest
import WidgetSandbox
import WidgetSandboxNova

class NovaTestCase: XCTestCase {
    override class func setUp() {
        super.setUp()
        QuickJSBackend.useNovaEverywhere()
        InProcessRendering.install()
        let logs = NSTemporaryDirectory() + "html-bubbles-tests-log"
        let logger = Logger(rootPath: logs, basePath: logs)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        _ = NSApplication.shared
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false, drawingHandler: { _ in true })
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in LoomImage(image) }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false), window: nil, animated: false)
    }

    func pump(_ seconds: TimeInterval, until: (() -> Bool)? = nil) { WidgetFeedFixture.pump(seconds, until: until) }

    func pump(until done: @escaping () -> Bool, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        pump(timeout, until: done)
        XCTAssertTrue(done(), file: file, line: line)
    }
}
