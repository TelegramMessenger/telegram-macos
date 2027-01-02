import AppKit
import LoomCore
import LoomUI
import ChatCore
import ChatModeTypes
import TelegramCore
import InputView
import LoomAppKit; import Colors; import TelegramTheme
import InputDataUI
import InputTextView
import XCTest
@testable import StoriesUI

final class StoryCaptionAccessibilityTests: XCTestCase {
    override func setUp() {
        StoriesTestTheme.installWithApplication()
        let accessibilityEnabled = Platform.accessibilityTreeEnabled
        Platform.accessibilityTreeEnabled = true
        addTeardownBlock { Platform.accessibilityTreeEnabled = accessibilityEnabled }
    }

    private static func elements(_ children: [Any]?) -> [NSAccessibilityElement] {
        let elements = (children ?? []).compactMap { $0 as? NSAccessibilityElement }
        return elements + elements.flatMap { Self.elements($0.accessibilityChildren()) }
    }

    private func chrome(_ frame: NSRect) throws -> LoomApplicationPage {
        LoomApplicationPage(id: "stories.viewer.chrome", document: try storyDocument("stories.viewer.chrome"), context: LoomUIContext(theme: .dark, localize: { localizedString($0) }), initialState: [:], frame: frame, trust: .app)
    }

    func testATooltipIsReadWhileItShowsAndLeavesTheAccessibilityTreeAtOnce() throws {
        let data: LoomRecord = ["story": .string("7.1"), "storyBottom": .int(600)], tooltip: LoomRecord = ["kind": .string("restricted"), "argument": .string("No stickers")]
        let view = LoomPlatformView.openPage(document: try storyDocument("stories.viewer"), context: LoomUIContext(theme: .dark, localize: { localizedString($0) }), initialState: ["data": .record(data)],
                            frame: NSRect(x: 0, y: 0, width: 900, height: 700), trust: .app, startsSources: false)
        show(view, style: .borderless)
        func reads(_ role: NSAccessibility.Role, _ text: String) -> Bool {
            view.updateNow()
            return Self.elements(view.accessibilityChildren()).contains { $0.accessibilityRole() == role && (($0.accessibilityValue() as? String) == text || $0.accessibilityLabel() == text) }
        }
        XCTAssertTrue(view.runtime.handle("showTooltip", [.record(tooltip)]))
        XCTAssertTrue(reads(.staticText, "No stickers"))
        let close = try XCTUnwrap(view.element(withId: "tooltipClose"))
        XCTAssertTrue(view.rect(of: try XCTUnwrap(view.element(withId: "tooltip"))).contains(view.rect(of: close)))
        XCTAssertTrue(view.runtime.handle("escape"))
        XCTAssertFalse(reads(.staticText, "No stickers"))
        XCTAssertNil(view.element(withId: "tooltip"))
    }

    func testClosingStopsTheCaptionLinkPreviewAndALaterHoverStartsNone() throws {
        let view = try chrome(.zero).platformView!
        var previews: [String] = []
        let interactions = TextViewInteractions(longHoverOnLink: { link, _ in previews.append(link as? String ?? ""); return nil })
        let hovers = ["open", "closed", "late"].map { ($0, StoryCaptionLinkHover()) }
        hovers[2].1.closed = true
        for (name, hover) in hovers { hover.move(target: name, view: view, interactions: interactions, value: { $0 }) }
        hovers[1].1.closed = true
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5))
        XCTAssertEqual(previews, ["open"])
    }

    func testTheChromeCaptionPublishesItsTextAndOpensTheCurrentLinks() throws {
        let page = try chrome(NSRect(x: 0, y: 0, width: 360, height: 640)), view = page.platformView!
        XCTAssertNil(page.view, "the app opens the chrome on the direct page")
        show(view, style: .borderless)
        var emitted: [(String, [Value])] = []
        page.onEvent = { emitted.append(($0, $1)) }

        let entities: [MessageTextEntity] = [.init(range: 0 ..< 9, type: .Bold), .init(range: 13 ..< 20, type: .TextUrl(url: "https://telegram.org"))]
        let value = try XCTUnwrap(ChatTextSpans(message: "Subscribe to Premium", entities: entities, fontSize: 13, color: .white, linkColor: .white, codeColor: .white,
                                                underlineLinks: true, link: { _, _ in "premium" }))
        let copy = try XCTUnwrap(value.copy(NSRange(location: 3, length: 17), trims: false, linkURL: { _ in nil }))
        XCTAssertEqual(copy.text, "scribe to Premium")
        XCTAssertEqual(copy.attributes, [.bold(0 ..< 6), .url(10 ..< 17, "https://telegram.org")])
        XCTAssertTrue(view.dispatch("setCaption", [.record([
            "on": .bool(true), "revealed": .bool(false), "animated": .bool(false), "text": .string("Subscribe to Premium"),
            "entities": LoomInputRichText.displayRecords(entities), "emoji": .record([:]), "size": .double(13), "spoken": .string("Subscribe to Premium"),
        ]), .double(360)]))
        view.updateNow()

        let elements = Self.elements(view.accessibilityChildren())
        XCTAssertTrue(elements.contains { $0.accessibilityRole() == .staticText && ($0.accessibilityValue() as? String) == "Subscribe to Premium" })
        let link = try XCTUnwrap(elements.first { $0.accessibilityRole() == .link })
        XCTAssertEqual(link.accessibilityLabel(), "Premium")
        XCTAssertTrue(link.accessibilityPerformPress())
        XCTAssertEqual(emitted.filter { $0.0 == "captionLink" }.map { $0.1.first?.asString }, ["13"])
        XCTAssertEqual(view.pageRect(id: "captionText")?.minX, 8)
    }
}
