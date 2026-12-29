import XCTest; import PlatformServices
import Foundation
import LoomCore
import LoomTelegram
import LoomUI
import TelegramCore
import TelegramTheme
import FoundationUtils
import Colors
@testable import PeerInfoUI

func checkProfileButton(_ row: PeerInfoRowItem, id: String = "r0", label: String? = nil, value: String? = nil, press: String? = nil) throws {
    let item = PeerInfoLoomRowsItem(CGSize(width: row.width, height: 100), stableId: 1, context: EntryTestContext(), rows: [row])
    let runtime = LoomRustSession(document: try PeerInfoLoomRowsItem.source.bundledDocument(), initialState: ["data": item.record()],
                              libraries: LoomLibraries([LoomTelegramLibraries.ui]), trust: .app)
    runtime.activateSources()
    _ = runtime.flush()
    var found: Element?
    runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
    let button = try XCTUnwrap(found)
    XCTAssertTrue(button.style.accessibilityRole == "button" || (button.style.accessibilityRole.isEmpty && button.kind == .button))
    if let label { XCTAssertEqual(button.style.accessibilityLabel, label) }
    if let value { XCTAssertEqual(button.style.accessibilityValue, .string(value)) }
    if let press { item.button(0, kind: press, control: nil) }
}

class PeerInfoInstalledTestCase: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }
}

final class PeerInfoEditPeerRowsTests: PeerInfoInstalledTestCase {
    private let inner = PlatformEdgeInsets(top: 11, left: 14, bottom: 11, right: 14)

    func testResetPhotoButtonKeepsItsLabelAndResetsOnce() throws {
        let user = testUser(id: 50, firstName: "Alicia", lastName: "Flores")
        var resets = 0
        let item = PeerInfoActionRowItem(CGSize(width: 400, height: 42), stableId: "reset", role: ["title": "Reset Photo"],
                                          avatarPeer: EnginePeer(user), viewType: .singleItem, action: { resets += 1 })
        XCTAssertEqual(item.avatarPeer?.id, user.id)
        try checkProfileButton(item, label: "Reset Photo", press: "row")
        XCTAssertEqual(resets, 1)
    }

    func testDisabledRowRunsItsDisabledActionOnTap() throws {
        var actions = 0
        var disabled = 0
        let enabled = PeerInfoActionRowItem(CGSize(width: 400, height: 40), stableId: 1, role: ["title": "On"], viewType: .singleItem, action: { actions += 1 })
        let off = PeerInfoActionRowItem(CGSize(width: 400, height: 40), stableId: 2, role: ["title": "Off", "enabled": false], viewType: .singleItem, action: { disabled += 1 })
        try checkProfileButton(enabled, label: "On", press: "row")
        try checkProfileButton(off, label: "Off", press: "row")
        XCTAssertEqual(actions, 1)
        XCTAssertEqual(disabled, 1)
    }

    func testActionHeightsForDisabledAndLoadingRows() throws {
        let actionRows = ["enabled": false, "loading": true].map { key, value in
            PeerInfoActionRowItem(CGSize(width: 420, height: 40), role: ["title": "A long title that truncates", key: .bool(value)], viewType: .modern(position: .single, insets: inner))
        }
        for width: CGFloat in [420, 180] {
            actionRows.forEach { _ = $0.makeSize(width, oldWidth: $0.width) }
            for row in actionRows { XCTAssertEqual(row.height, inner.top + inner.bottom + TextSystem.singleLineHeight(for: .normal(.title))) }
        }
        for title in ["Short", "A very long action row title that truncates nicely", "مرحبا بالعالم الطويل جدا", "Profile 🎉🔥👨‍👩‍👧‍👦", ""] {
            let modern = PeerInfoActionRowItem(CGSize(width: 220, height: 40), role: ["title": .string(title), "detail": "42"], viewType: .modern(position: .single, insets: inner))
            let legacy = PeerInfoActionRowItem(CGSize(width: 220, height: 40), role: ["title": .string(title)], viewType: .legacy)
            XCTAssertEqual(modern.height, inner.top + inner.bottom + (title.isEmpty ? 0 : TextSystem.singleLineHeight(for: .normal(.title))), title)
            XCTAssertEqual(legacy.height, 40, title)
            try checkProfileButton(modern, label: title, value: "42")
        }
    }

}
