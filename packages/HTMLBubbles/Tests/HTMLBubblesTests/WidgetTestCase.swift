import ColorPalette
import LoomUI
import TelegramCore
import TelegramTheme
import XCTest

class WidgetTestCase: XCTestCase {
    override class func setUp() {
        super.setUp()
        let logs = NSTemporaryDirectory() + "html-bubbles-tests-log"
        let logger = Logger(rootPath: logs, basePath: logs)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        let image = LoomImage(size: CGSize(width: 16, height: 16))
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in image }, icons: { generateIcons(from: $0, bubbled: $1) }, setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: .init(), liquidGlass: false), window: nil, animated: false)
    }

    static func pump(_ seconds: TimeInterval, until: (() -> Bool)? = nil) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline && !(until?() ?? false) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func pump(_ seconds: TimeInterval, until: (() -> Bool)? = nil) { Self.pump(seconds, until: until) }

    func pump(until done: @escaping () -> Bool, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        pump(timeout, until: done)
        XCTAssertTrue(done(), file: file, line: line)
    }
}
