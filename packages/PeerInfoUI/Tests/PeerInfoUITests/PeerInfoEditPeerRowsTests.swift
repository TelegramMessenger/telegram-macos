import XCTest; import PlatformServices
import Foundation
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import FoundationUtils
import Colors
@testable import PeerInfoUI

final class PeerInfoEditPeerRowsTests: XCTestCase {
    private let inner = PlatformEdgeInsets(top: 11, left: 14, bottom: 11, right: 14)

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testResetPhotoButtonKeepsItsLabelAndResetsOnce() {
        let user = testUser(id: 50, firstName: "Alicia", lastName: "Flores")
        var resets = 0
        let item = PeerInfoActionRowItem(CGSize(width: 400, height: 42), stableId: "reset", name: "Reset Photo",
                                          avatarPeer: user, viewType: .singleItem, action: { resets += 1 })
        XCTAssertEqual(item.avatarPeer?.id, user.id)
        XCTAssertEqual(item.accessibilityRole, .button)
        XCTAssertEqual(item.accessibilityLabel, "Reset Photo")
        XCTAssertFalse(item.accessibilityIncludesChildren)
        XCTAssertTrue(item.accessibilityPerformPress())
        XCTAssertEqual(resets, 1)
    }

    func testDisabledRowRunsItsDisabledActionOnTap() {
        var actions = 0
        var disabled = 0
        let enabled = PeerInfoActionRowItem(CGSize(width: 400, height: 40), stableId: 1, name: "On", viewType: .singleItem, action: { actions += 1 })
        let off = PeerInfoActionRowItem(CGSize(width: 400, height: 40), stableId: 2, name: "Off", viewType: .singleItem, action: { actions += 1 }, enabled: false, disabledAction: { disabled += 1 })
        XCTAssertTrue(enabled.accessibilityPerformPress())
        XCTAssertTrue(off.accessibilityPerformPress())
        XCTAssertEqual(actions, 1)
        XCTAssertEqual(disabled, 1)
    }

    func testActionHeightsForDisabledAndLoadingRows() {
        let variants: [(PeerInfoInteractedType, Bool)] = [(.next, false), (.loading, true)]
        let actionRows = variants.map { type, enabled in
            PeerInfoActionRowItem(CGSize(width: 420, height: 40), name: "A long title that truncates",
                                  type: type, viewType: .modern(position: .single, insets: inner), enabled: enabled)
        }
        for width: CGFloat in [420, 180] {
            actionRows.forEach { _ = $0.makeSize(width, oldWidth: $0.width) }
            for row in actionRows { XCTAssertEqual(row.height, inner.top + inner.bottom + TextSystem.singleLineHeight(for: .normal(.title))) }
        }
        for title in ["Short", "A very long action row title that truncates nicely", "مرحبا بالعالم الطويل جدا", "Profile 🎉🔥👨‍👩‍👧‍👦", ""] {
            let modern = PeerInfoActionRowItem(CGSize(width: 220, height: 40), name: title, type: .nextContext("42"), viewType: .modern(position: .single, insets: inner))
            let legacy = PeerInfoActionRowItem(CGSize(width: 220, height: 40), name: title, viewType: .legacy)
            XCTAssertEqual(modern.height, inner.top + inner.bottom + (title.isEmpty ? 0 : TextSystem.singleLineHeight(for: .normal(.title))), title)
            XCTAssertEqual(legacy.height, 40, title)
            XCTAssertEqual(modern.accessibilityLabel, title.isEmpty ? nil : title)
            XCTAssertEqual(modern.accessibilityValue, "42")
        }
    }

}
