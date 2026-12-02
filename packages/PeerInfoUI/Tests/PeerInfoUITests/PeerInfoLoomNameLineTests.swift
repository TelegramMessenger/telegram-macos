import XCTest
import AppKit
import LoomUI
import TGUIKit
import TelegramTheme
@testable import PeerInfoUI

final class PeerInfoLoomNameLineTests: XCTestCase {
    private let names = [
        "Alice Cooper",
        "Lab Bot",
        "W",
        "Жанна Агузарова",
        "李小龙",
        "مرحبا بالعالم",
        "Émile Zola 👋",
        "Name with trailing space ",
        "A considerably longer profile name that will not fit",
    ]

    private let limits: [CGFloat] = [.greatestFiniteMagnitude, 400, 180, 90]

    func testNameShapingAcrossTheCollapse() throws {
        for name in names {
            for progress in [CGFloat(0), 0.25, 0.5, 0.75, 1] {
                let size = FontSize.huge + (FontSize.title - FontSize.huge) * progress
                let text = NSAttributedString.initialize(string: name, color: .black, font: .medium(size))
                for limit in limits {
                    let layout = try XCTUnwrap(PeerInfoHeaderText(text, width: limit, alignment: .center).layout)
                    XCTAssertEqual(layout.lines.count, 1)
                    XCTAssertEqual(layout.string as String, name)
                }
            }
        }
    }

    func testTopicCaptionMatchesTheNativePillAndGlyphGeometry() throws {
        let fill = NSColor.systemBlue.withAlphaComponent(0.2)
        for title in ["Hiking club", "منتدى المدينة", "日本語のフォーラム"] {
            let text = NSAttributedString.initialize(string: title, color: .systemBlue, font: .medium(.text))
            for width in [CGFloat(72), 180] {
                let reference = TextViewLayout(text, maximumNumberOfLines: 1, alignment: .center, alwaysStaticItems: true)
                reference.measure(width: width)
                reference.generateAutoBlock(backgroundColor: fill)
                let layout = try XCTUnwrap(PeerInfoHeaderText(text, width: width, alignment: .center, topicBackground: fill).layout)
                let line = try XCTUnwrap(reference.lines.first)
                let origin = try XCTUnwrap(layout.origins.first)
                XCTAssertEqual(layout.size, reference.layoutSize)
                XCTAssertEqual(layout.decoration?.bounds.size, CGSize(width: layout.size.width, height: line.frame.height + 5))
                XCTAssertEqual(origin.x, reference.penOffset(for: line))
                XCTAssertEqual(origin.y, line.frame.minY)
            }
        }
    }

    func testEmptyTopicCaptionDoesNotCreateAPill() {
        let caption = PeerInfoHeaderText(NSAttributedString(string: ""), width: 180,
                                         alignment: .center, topicBackground: .systemBlue)
        XCTAssertNil(caption.layout)
        XCTAssertEqual(caption.size, .zero)
    }

    func testIdentityWithoutAPeerHasNoBadgeTransitionSource() {
        let identity = PeerInfoPageHeaderIdentity(registry: LoomHostText(keepsTextForRegistration: true))
        XCTAssertNil(identity.badgeFrame(in: NSView()))
    }
}
