import PlatformServices
import XCTest
@testable import TelegramIconsTheme

private final class Icon {}

final class TelegramIconsDisplayTests: XCTestCase {
    private let redraw = TelegramIconsDisplay.redraw

    override func tearDown() {
        TelegramIconsDisplay.setColorSpace(nil)
        TelegramIconsDisplay.redraw = redraw
        super.tearDown()
    }

    func testAnIconIsDrawnOnceAndOnlyWhenSomebodyAsksForIt() {
        var calls: [TelegramIconsTheme.Key: Int] = [:]
        let theme = TelegramIconsTheme { key in
            calls[key, default: 0] += 1
            return Icon()
        }
        XCTAssertTrue(calls.isEmpty)
        for key in TelegramIconsTheme.Key.allCases { XCTAssertTrue(theme.image(key) === theme.image(key)) }
        XCTAssertEqual(calls.count, TelegramIconsTheme.Key.allCases.count)
        XCTAssertTrue(calls.values.allSatisfy { $0 == 1 })
    }

    func testAnIconIsRedrawnOnceForTheDisplay() {
        let drawn = Icon(), shown = Icon()
        var asked: [PlatformColorSpace] = []
        TelegramIconsDisplay.redraw = { image, space in
            XCTAssertTrue(image === drawn)
            asked.append(space)
            return shown
        }
        TelegramIconsDisplay.setColorSpace(.displayP3)
        let theme = TelegramIconsTheme { _ in drawn }
        XCTAssertTrue(theme.image(.chatSearch) === shown)
        XCTAssertTrue(theme.image(.chatSearch) === shown)
        XCTAssertEqual(asked, [.displayP3])
    }

    func testAnIconStaysAsItIsWithoutADisplayAndWhenThePlatformHasNothingToDo() {
        let drawn = Icon()
        var asked = 0
        TelegramIconsDisplay.redraw = { _, _ in
            asked += 1
            return nil
        }
        XCTAssertTrue(TelegramIconsDisplay.prepare(drawn) === drawn)
        XCTAssertEqual(asked, 0)
        TelegramIconsDisplay.setColorSpace(.sRGB)
        XCTAssertTrue(TelegramIconsDisplay.prepare(drawn) === drawn)
        XCTAssertEqual(asked, 1)
        TelegramIconsDisplay.redraw = redraw
        XCTAssertTrue(TelegramIconsDisplay.prepare(drawn) === drawn)
    }

    func testThreadsThatAskAtTheSameTimeGetTheSameImage() {
        let theme = TelegramIconsTheme { _ in Icon() }, lock = NSLock()
        var images: [ObjectIdentifier: AnyObject] = [:]
        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            let image = theme.image(.chatActions)
            lock.withLock { images[ObjectIdentifier(image)] = image }
        }
        XCTAssertEqual(images.count, 1)
    }
}
