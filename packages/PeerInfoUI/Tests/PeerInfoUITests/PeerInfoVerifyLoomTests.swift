import XCTest
import AppKit
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
@testable import PeerInfoUI

final class PeerInfoVerifyLoomTests: XCTestCase {
    static let behaviors = [
        "1. The chip is drawn by the bundled peer.info.verify Loom document",
        "2. The chip is not ready (nothing drawn) until the verification emoji file has loaded",
        "3. The name is the peer title in the theme text colour at .normal(.title), one line, measured at the row width minus 40 (longer titles truncate)",
        "4. The chip fill is the theme grayForeground colour",
        "5. The name is drawn from host text registered under \"name\"",
        "6. The chip is labelled with the peer title for accessibility",
        "7. The emoji is the session's own native media, named peerVerify:emoji",
    ]

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func shaped(_ title: String, width: CGFloat) throws -> LoomHostTextLayout {
        let text = NSAttributedString.initialize(string: title, color: theme.colors.text, font: .normal(.title))
        return try XCTUnwrap(TextSystem.shapeAttributedText(text, maxWidth: width, alignment: .natural, lineLimit: 1))
    }

    func testTheBundledDocumentIsTheVerifyChip() throws {
        let document = try PeerInfoVerifyLoomView.source.bundledDocument()
        XCTAssertTrue(PeerInfoVerifyLoomLibrary.supports(document), Self.behaviors[0])
    }

    func testNotReadyWithoutTheEmoji() throws {
        let session = PeerInfoVerifyLoomSession(paletteIdentity: LoomTheme.light.identity)
        session.setSize(NSMakeSize(300, 40))
        guard case let .record(record) = session.record else { return XCTFail(Self.behaviors[1]) }
        XCTAssertEqual(record["ready"], .bool(false), Self.behaviors[1])
        XCTAssertEqual(record["spans"], .list([]), Self.behaviors[1])
        XCTAssertEqual(record["label"], .string(""), Self.behaviors[1])
        XCTAssertNil(session.chipFill, Self.behaviors[3])
    }

    func testReadyChipRecord() throws {
        let session = PeerInfoVerifyLoomSession(paletteIdentity: LoomTheme.light.identity)
        session.setSize(NSMakeSize(300, 40))
        session.present(.make(title: "Alice", width: 300, registry: session.registry, paletteIdentity: LoomTheme.light.identity))
        guard case let .record(record) = session.record else { return XCTFail(Self.behaviors[1]) }
        XCTAssertEqual(record["ready"], .bool(true), Self.behaviors[1])
        XCTAssertEqual(record["w"], .double(300), Self.behaviors[2])
        XCTAssertEqual(record["h"], .double(40), Self.behaviors[2])
        XCTAssertEqual(record["label"], .string("Alice"), Self.behaviors[5])
        XCTAssertEqual(session.chipFill, theme.colors.grayForeground, Self.behaviors[3])
        let layout = try shaped("Alice", width: 300 - 40)
        XCTAssertEqual(record["nameW"], .double(Double(layout.size.width)), Self.behaviors[2])
        XCTAssertEqual(record["nameH"], .double(Double(layout.size.height)), Self.behaviors[2])
        guard case let .list(spans) = record["spans"], spans.count == 1, case let .record(span) = spans[0] else {
            return XCTFail(Self.behaviors[4])
        }
        XCTAssertEqual(span["text"], .string("Alice"), Self.behaviors[4])
        XCTAssertEqual(span["host"], .string("name"), Self.behaviors[4])
        XCTAssertNotNil(session.media("peerVerify:emoji"), Self.behaviors[6])
        XCTAssertNil(session.media("peerVerify:other"), Self.behaviors[6])
    }

    func testLongTitlesTruncateAtTheRowWidthMinus40() throws {
        let title = String(repeating: "Verified ", count: 30)
        let session = PeerInfoVerifyLoomSession(paletteIdentity: LoomTheme.light.identity)
        let chip = PeerInfoVerifyLoomChip.make(title: title, width: 260, registry: session.registry, paletteIdentity: LoomTheme.light.identity)
        XCTAssertEqual(chip.nameSize, try shaped(title, width: 260 - 40).size, Self.behaviors[2])
        XCTAssertLessThanOrEqual(chip.nameSize.width, 260 - 40 + 1, Self.behaviors[2])
        XCTAssertLessThan(chip.nameSize.width, try shaped(title, width: .greatestFiniteMagnitude).size.width, Self.behaviors[2])
        XCTAssertGreaterThan(chip.nameSize.width, 150, Self.behaviors[2])
    }
}
