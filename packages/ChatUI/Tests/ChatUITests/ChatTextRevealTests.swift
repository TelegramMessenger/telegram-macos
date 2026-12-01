import XCTest
import AppKit
import TGUIKit
@testable import ChatUI

final class RichDraftRevealControllerTests: XCTestCase {
    func testStreamingCursorReachesBoundaryAfterGrowingUpdate() {
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 100, durationMultiplier: 10.0)
        controller.observeUpdate(latestLength: 100, at: 0.0)
        for frame in 0 ..< 60 {
            _ = controller.tick(now: Double(frame) / 60.0)
        }
        XCTAssertLessThan(controller.currentGlyphCount, 100)
        controller.observeUpdate(latestLength: 200, at: 1.0)
        for frame in 60 ... 600 {
            _ = controller.tick(now: Double(frame) / 60.0)
        }
        XCTAssertEqual(controller.currentGlyphCount, 200)
    }
}

final class ChatTextRevealScheduleTests: XCTestCase {
    func testHistoryMessageIsNotRevealed() {
        XCTAssertFalse(ChatTextReveal.update("history", text: "Old reply", at: 10))
        XCTAssertNil(ChatTextReveal.schedule("history"))
    }

    func testThinkingThenTextRevealsFromTheFirstCharacter() {
        ChatTextReveal.begin("first")
        XCTAssertTrue(ChatTextReveal.update("first", text: "Hello world", at: 100))
        let schedule = ChatTextReveal.schedule("first")!
        XCTAssertEqual(schedule.head(at: 100), 0)
        XCTAssertEqual(schedule.alpha(0, at: 100), 0)
        let end = 100 + 11 / ChatTextRevealSchedule.baseSpeed
        XCTAssertEqual(schedule.head(at: end), 11, accuracy: 0.001)
        XCTAssertEqual(schedule.alpha(10, at: 100 + 10 / ChatTextRevealSchedule.baseSpeed + ChatTextRevealSchedule.fadeDuration * 0.5), 0.5, accuracy: 0.001)
        XCTAssertFalse(schedule.isFinished(at: end + 0.1))
        XCTAssertTrue(schedule.isFinished(at: end + ChatTextRevealSchedule.fadeDuration + 0.001))
        XCTAssertEqual(schedule.alpha(10, at: end + ChatTextRevealSchedule.fadeDuration + 0.001), 1)
    }

    func testAppendedTextContinuesWithoutChangingVisibleCharacters() {
        ChatTextReveal.begin("grow")
        _ = ChatTextReveal.update("grow", text: "Hello", at: 0)
        let before = ChatTextReveal.schedule("grow")!
        let alphas = (0 ..< 5).map { before.alpha(Double($0), at: 0.03) }
        let head = before.head(at: 0.03)
        _ = ChatTextReveal.update("grow", text: "Hello world, this is longer", at: 0.03)
        let after = ChatTextReveal.schedule("grow")!
        XCTAssertEqual(after.head(at: 0.03), head, accuracy: 0.0001)
        for index in 0 ..< 5 {
            XCTAssertEqual(after.alpha(Double(index), at: 0.03), alphas[index], accuracy: 0.0001)
        }
        XCTAssertGreaterThan(after.head(at: 0.1), head)
    }

    func testWaitingTailFinishesFadingBeforeMoreTextArrives() {
        ChatTextReveal.begin("wait")
        _ = ChatTextReveal.update("wait", text: "Hi there", at: 0)
        let schedule = ChatTextReveal.schedule("wait")!
        let end = 8 / ChatTextRevealSchedule.baseSpeed
        XCTAssertEqual(schedule.alpha(7, at: end + ChatTextRevealSchedule.fadeDuration + 0.01), 1)
        _ = ChatTextReveal.update("wait", text: "Hi there, friend", at: 2)
        let next = ChatTextReveal.schedule("wait")!
        XCTAssertEqual(next.alpha(7, at: 2), 1)
        XCTAssertEqual(next.alpha(8, at: 2), 0)
        XCTAssertEqual(next.alpha(8, at: 2.01), CGFloat(0.01 / ChatTextRevealSchedule.fadeDuration), accuracy: 0.001)
    }

    func testBacklogDrainsWithinTheMaximumLag() {
        ChatTextReveal.begin("burst")
        let text = String(repeating: "a", count: 400)
        _ = ChatTextReveal.update("burst", text: text, at: 0)
        let schedule = ChatTextReveal.schedule("burst")!
        XCTAssertEqual(schedule.head(at: ChatTextRevealSchedule.maxLag), 400, accuracy: 0.01)
    }

    func testChangedEarlierTextRevealsAgainFromTheChange() {
        ChatTextReveal.begin("markdown")
        _ = ChatTextReveal.update("markdown", text: "Use **bo", at: 0)
        _ = ChatTextReveal.update("markdown", text: "Use bold text", at: 5)
        let schedule = ChatTextReveal.schedule("markdown")!
        XCTAssertEqual(schedule.alpha(3, at: 5), 1)
        XCTAssertEqual(schedule.alpha(4, at: 5), 0)
        XCTAssertEqual(schedule.head(at: 5), 4, accuracy: 0.0001)
    }

    func testRepeatedIdenticalUpdatesKeepTheSchedule() {
        ChatTextReveal.begin("same")
        _ = ChatTextReveal.update("same", text: "Stable text", at: 0)
        let first = ChatTextReveal.schedule("same")!
        _ = ChatTextReveal.update("same", text: "Stable text", at: 0.05)
        let second = ChatTextReveal.schedule("same")!
        XCTAssertEqual(first.head(at: 0.08), second.head(at: 0.08))
        XCTAssertEqual(first.segments.count, second.segments.count)
    }
}

final class ChatTextRevealMaskTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        System.liquidGlass = false
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand", "Icon_CopyCode", "Icon_Menu_More"] where NSImage(named: name) == nil {
            let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
                NSColor.black.setFill()
                rect.fill()
                return true
            }
            _ = image.setName(name)
            ChatTextRevealMaskTests.retained.append(image)
        }
    }
    private static var retained: [NSImage] = []

    private func layout(_ text: String, width: CGFloat) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: text, color: .black, font: .systemFont(ofSize: 14)))
        layout.measure(width: width)
        return layout
    }

    private func alphas(_ band: CAGradientLayer) -> [CGFloat] {
        return (band.colors as? [CGColor] ?? []).map { $0.alpha }
    }

    func testHeadLineFadesAndLaterLinesStayHidden() {
        let text = "The last tram was leaving over the bridges, letters lay soaked in a pocket, and he rode to the place where a whole street once knew how to live."
        let layout = self.layout(text, width: 180)
        XCTAssertGreaterThan(layout.lines.count, 3)
        ChatTextReveal.begin("mask")
        _ = ChatTextReveal.update("mask", text: text, at: 0)
        let schedule = ChatTextReveal.schedule("mask")!
        let second = layout.lines[1]
        let middle = Double(second.range.location + second.range.length / 2)
        let segment = schedule.segments.last!
        let time = segment.time(of: middle)
        let mask = ChatTextRevealMask()
        mask.update(blocks: [.init(frame: NSRect(origin: .zero, size: layout.layoutSize), layout: layout, location: 0)], size: layout.layoutSize, schedule: schedule, at: time)
        let sublayers = mask.layer.sublayers ?? []
        let solid = sublayers[0]
        let bands = sublayers.compactMap { $0 as? CAGradientLayer }.filter { !$0.isHidden }
        XCTAssertFalse(bands.isEmpty)
        let lastBand = bands.last!
        XCTAssertLessThan(lastBand.frame.minY, layout.lines[2].frame.minY)
        XCTAssertEqual(alphas(lastBand).last ?? 1, 0, accuracy: 0.001)
        XCTAssertLessThanOrEqual(solid.frame.maxY, lastBand.frame.minY + 0.5)
        for band in bands {
            let values = alphas(band)
            XCTAssertEqual(values, values.sorted(by: >), "alpha must fall along the line")
        }
        let headX = second.frame.minX + CTLineGetOffsetForStringIndex(second.line, Int(middle), nil)
        let locations = (lastBand.locations ?? []).map { CGFloat($0.doubleValue) * lastBand.frame.width + lastBand.frame.minX }
        let zeroAt = zip(locations, alphas(lastBand)).first(where: { $0.1 < 0.001 })?.0 ?? .infinity
        XCTAssertEqual(zeroAt, headX, accuracy: 4)
    }

    func testFinishedRevealShowsEverythingSolid() {
        let text = "Short reply that is fully shown."
        let layout = self.layout(text, width: 400)
        ChatTextReveal.begin("done")
        _ = ChatTextReveal.update("done", text: text, at: 0)
        let schedule = ChatTextReveal.schedule("done")!
        let mask = ChatTextRevealMask()
        mask.update(blocks: [.init(frame: NSRect(origin: .zero, size: layout.layoutSize), layout: layout, location: 0)], size: layout.layoutSize, schedule: schedule, at: 10)
        let sublayers = mask.layer.sublayers ?? []
        XCTAssertGreaterThanOrEqual(sublayers[0].frame.maxY, layout.layoutSize.height)
        XCTAssertTrue(sublayers.compactMap { $0 as? CAGradientLayer }.allSatisfy { $0.isHidden })
    }
}
