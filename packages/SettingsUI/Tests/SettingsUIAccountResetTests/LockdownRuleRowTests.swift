import XCTest
import AppKit
import ColorPalette
import GeneralRows
import TelegramTheme
import ThemeSettings
import TGUIKit
@testable import SettingsUI

final class LockdownRuleRowTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testVoiceOverReadsTheCategorySelectionAndDescriptionAndCanChangeTheRule() {
        var selected: Int?
        let item = LockdownRuleRowItem(NSMakeSize(640, 100), stableId: 0, title: "Bot chats", subtitle: "Opening private chats with bots", titles: ["Allow", "Ask", "Never"], selectedIndex: 1, viewType: .singleItem, select: { selected = $0 })
        XCTAssertEqual(item.accessibilityLabel, "Bot chats")
        XCTAssertEqual(item.accessibilityValue, "Ask")
        XCTAssertEqual(item.accessibilityHelp, "Opening private chats with bots")
        XCTAssertEqual(item.accessibilityRole, .radioGroup)
        XCTAssertFalse(item.accessibilityIncludesChildren)
        let actions = item.accessibilityCustomActions ?? []
        XCTAssertEqual(actions.map { $0.name }, ["Allow", "Never"])
        XCTAssertTrue(actions[1].handler?() ?? false)
        XCTAssertEqual(selected, 2)
    }

    func testRowsKeepTextAndSegmentsSeparateAtRegularAndNarrowWidthsInBothThemes() throws {
        for palette in [dayClassicPalette, darkPalette] {
            let presentation = generateTheme(palette: palette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
            telegramUpdateTheme(presentation, window: nil, animated: false)
            for width: CGFloat in [640, 380] {
                let title = "Media previews and stickers"
                let subtitle = "Content from people outside your contacts"
                let item = LockdownRuleRowItem(NSMakeSize(width, 100), stableId: 0, title: title, subtitle: subtitle, titles: ["Allow", "Ask", "Never"], selectedIndex: 1, viewType: .singleItem, select: { _ in })
                _ = item.makeSize(width)
                let viewClass = try XCTUnwrap(item.viewClass() as? TableRowView.Type)
                let row = viewClass.init(frame: NSMakeRect(0, 0, width, item.height))
                row.set(item: item, animated: false)
                row.layout()
                let views = descendants(row)
                let segments = try XCTUnwrap(views.compactMap { $0 as? FilledGlassSegmentView }.first)
                let titleView = try XCTUnwrap(views.compactMap { $0 as? TextView }.first { $0.textLayout?.attributedString.string == title })
                let subtitleView = try XCTUnwrap(views.compactMap { $0 as? TextView }.first { $0.textLayout?.attributedString.string == subtitle })
                let segmentFrame = row.convert(segments.bounds, from: segments)
                let titleFrame = row.convert(titleView.bounds, from: titleView)
                let subtitleFrame = row.convert(subtitleView.bounds, from: subtitleView)
                XCTAssertFalse(segmentFrame.intersects(titleFrame))
                XCTAssertFalse(segmentFrame.intersects(subtitleFrame))
                XCTAssertTrue(row.bounds.contains(segmentFrame))
                XCTAssertTrue(row.bounds.contains(titleFrame))
                XCTAssertTrue(row.bounds.contains(subtitleFrame))
                XCTAssertTrue(segments.isCompact)
                XCTAssertEqual(segments.controlHeight, FilledGlassSegmentView.compactHeight)
                XCTAssertEqual(segmentFrame.height, FilledGlassSegmentView.compactHeight)
                XCTAssertLessThanOrEqual(segmentFrame.width, 210)
                if width == 640 {
                    XCTAssertGreaterThan(segmentFrame.minX, titleFrame.maxX)
                } else {
                    XCTAssertGreaterThan(segmentFrame.minY, subtitleFrame.maxY)
                }
            }
        }
    }

    private func descendants(_ view: NSView) -> [NSView] {
        return view.subviews.flatMap { [$0] + descendants($0) }
    }
}
