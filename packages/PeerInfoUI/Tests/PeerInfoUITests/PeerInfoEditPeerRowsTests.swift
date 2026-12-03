import XCTest
import AppKit
import LoomCore
import TelegramTheme
import TGUIKit
@testable import PeerInfoUI

final class PeerInfoEditPeerRowsTests: XCTestCase {
    static let legacyBehaviours = [
        "resetPhoto: 42pt row, 30pt round avatar of the user's public photo at the leading inner inset, centred vertically",
        "resetPhoto: title in the action style (accent, or the contact edit accent) at innerInset.left * 2 + 24, centred vertically",
        "resetPhoto: tap runs arguments.resetPhoto; highlight is the row theme highlight or grayHighlight",
        "resetPhoto: separator from the leading inner inset across the card when the row has a border",
        "botLinkedCommunity: 50pt row, 36pt avatar at the leading inner inset, medium title after photo + min(10, inset)",
        "botLinkedCommunity: tap opens the linked community; separator starts at the title and runs to the trailing inner inset",
        "both rows join the Loom edit fold with B2's rows so the photo and community cards are one Loom card again",
        "both rows always fold into the Loom edit card; there is no switch back to the legacy rows",
    ]

    private let inner = NSEdgeInsets(top: 11, left: 14, bottom: 11, right: 14)

    func testResetPhotoLayoutCentresAvatarAndTitle() {
        let layout = PeerInfoEditPeerRows.resetPhotoLayout(height: 42, blockWidth: 400, inner: inner, textSize: NSMakeSize(120, 17), border: false)
        XCTAssertEqual(layout.avatar, NSMakeRect(14, 6, 30, 30))
        XCTAssertEqual(layout.text, NSMakePoint(52, 13))
        XCTAssertNil(layout.border)
    }

    func testResetPhotoBorderSpansTheCardFromTheLeadingInset() {
        let layout = PeerInfoEditPeerRows.resetPhotoLayout(height: 42, blockWidth: 400, inner: inner, textSize: NSMakeSize(120, 17), border: true)
        XCTAssertEqual(layout.border?.minX, 14)
        XCTAssertEqual(layout.border?.width, 372)
        XCTAssertEqual(layout.border?.maxY, 42)
    }

    func testLinkedCommunityLayoutPlacesTitleAfterThePhoto() {
        let layout = PeerInfoEditPeerRows.linkedPeerLayout(height: 50, blockWidth: 400, inner: inner, photoSize: NSMakeSize(36, 36), titleSize: NSMakeSize(90, 17), border: true)
        XCTAssertEqual(layout.avatar, NSMakeRect(14, 7, 36, 36))
        XCTAssertEqual(layout.text, NSMakePoint(60, 17))
        XCTAssertEqual(layout.border?.minX, 60)
        XCTAssertEqual(layout.border?.width, 326)
    }

    func testLinkedCommunityWithoutBorderHasNoSeparator() {
        let layout = PeerInfoEditPeerRows.linkedPeerLayout(height: 50, blockWidth: 400, inner: inner, photoSize: NSMakeSize(36, 36), titleSize: NSMakeSize(90, 17), border: false)
        XCTAssertNil(layout.border)
    }

    func testLinkedCommunityReservesTheNativeTrustWidth() {
        let outer = NSEdgeInsets(left: 20, right: 20)
        let widths = [(220.0, false, false, 106.0), (220.0, true, false, 86.0), (220.0, false, true, 86.0),
                      (220.0, true, true, 66.0), (900.0, false, false, 786.0), (900.0, true, false, 766.0)]
        for (tableWidth, scam, fake, expected) in widths {
            let width = PeerInfoEditPeerRows.linkedPeerTitleWidth(tableWidth: tableWidth, inner: inner, outer: outer, textInset: 46,
                                                                 isScam: scam, isFake: fake)
            XCTAssertEqual(width, expected)
        }
    }

    func testPressColorFollowsTheRowTheme() {
        XCTAssertEqual(PeerInfoEditPeerRows.pressColor(nil), "highlight")
        let coloured = PeerInfoCardAppearance.contactEditTheme(edge: NSColor(srgbRed: 0.2, green: 0.45, blue: 0.9, alpha: 1))
        XCTAssertEqual(PeerInfoEditPeerRows.pressColor(coloured), "clear")
        let plain = PeerInfoCardAppearance.contactEditTheme(edge: nil)
        XCTAssertEqual(PeerInfoEditPeerRows.pressColor(plain), PeerInfoLoomRowsItem.hex(theme.colors.grayHighlight))
    }

    func testHostedTitleKeepsTextAndReusesRegistration() throws {
        let text = PeerInfoEditPeerText()
        let name = NSAttributedString.initialize(string: "Reset", color: .red, font: .medium(.title))
        let title = text.title(.resetPhoto, source: name, width: 200)
        XCTAssertEqual(title.source, name)
        guard case let .record(span)? = title.spans.asList?.first else { return XCTFail() }
        XCTAssertEqual(span["text"]?.asString, "Reset")
        XCTAssertEqual(span["host"]?.asString, "resetPhoto")
        XCTAssertNotNil(span["gen"]?.asInt)
        XCTAssertEqual(text.title(.resetPhoto, source: name, width: 200).spans, title.spans)
        text.reconcile([])
        XCTAssertNotEqual(text.title(.resetPhoto, source: name, width: 200).spans, title.spans)
    }

    func testRightToLeftTitleKeepsSizeAndReregistersAcrossBackings() {
        let text = PeerInfoEditPeerText()
        let name = NSAttributedString.initialize(string: "نادي الفلك وتاريخ العالم", color: .white, font: .medium(.title))
        text.backingScale = 1
        let one = text.title(.linkedCommunity, source: name, width: 75)
        text.backingScale = 2
        let two = text.title(.linkedCommunity, source: name, width: 75)
        XCTAssertEqual(one.size, two.size)
        XCTAssertNotEqual(one.spans, two.spans)
    }

    func testRecordIgnoresRowsOutsideItsScope() {
        let row = PeerInfoRowItem(NSMakeSize(400, 40), height: 40, stableId: 1, viewType: .singleItem)
        XCTAssertFalse(PeerInfoEditPeerRows.handles(row))
        XCTAssertNil(PeerInfoEditPeerRows.record(row, index: 0, text: PeerInfoEditPeerText()))
        XCTAssertTrue(PeerInfoEditPeerRows.avatarPeers([row]).isEmpty)
    }

    func testDisabledRowRunsItsDisabledActionOnTap() {
        var actions = 0
        var disabled = 0
        let enabled = PeerInfoActionRowItem(NSMakeSize(400, 40), stableId: 1, name: "On", viewType: .singleItem, action: { actions += 1 })
        let off = PeerInfoActionRowItem(NSMakeSize(400, 40), stableId: 2, name: "Off", viewType: .singleItem, action: { actions += 1 }, enabled: false, disabledAction: { disabled += 1 })
        PeerInfoEditPeerRows.tap(enabled)
        PeerInfoEditPeerRows.tap(off)
        XCTAssertEqual(actions, 1)
        XCTAssertEqual(disabled, 1)
    }

    func testActionModelHeightMatchesNativeForDisabledAndLoadingRows() {
        let variants: [(PeerInfoInteractedType, Bool)] = [(.next, false), (.loading, true)]
        let actionRows = variants.map { type, enabled in
            let row = PeerInfoActionRowItem(NSMakeSize(420, 40), name: "A long title that truncates",
                                               type: type, viewType: .modern(position: .single, insets: inner), enabled: enabled)
            return row
        }
        for width: CGFloat in [420, 180] {
            actionRows.forEach { _ = $0.makeSize(width, oldWidth: $0.width) }
            let loomHeight = PeerInfoLoomEditItem.modelHeight(actionRows)
            XCTAssertEqual(loomHeight, actionRows.reduce(0) { $0 + $1.height })
        }
    }

}
