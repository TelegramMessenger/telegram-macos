import XCTest
import Cocoa
@testable import WalletUI

@available(macOS 10.15, *)
final class WalletHomeLoomMediaTests: WalletUITestCase {
    func testCardHeightMatchesLegacyRow() {
        for width in [CGFloat(300), 340, 360, 381] {
            XCTAssertEqual(WalletHomeLoomMedia.cardHeight(width), ceil(width * walletCardReferenceSize.height / walletCardReferenceSize.width))
        }
        XCTAssertEqual(WalletHomeLoomMedia.cardHeight(370), 220)
    }

    func testCollapseFractionFollowsLegacyScrollCollapse() {
        XCTAssertEqual(WalletHomeLoomMedia.collapseFraction(offset: 0, cardHeight: 220), 0)
        XCTAssertEqual(WalletHomeLoomMedia.collapseFraction(offset: 116, cardHeight: 220), 0.5)
        XCTAssertEqual(WalletHomeLoomMedia.collapseFraction(offset: -10, cardHeight: 220), -10.0 / 232.0)
        XCTAssertEqual(WalletHomeLoomMedia.collapseFraction(offset: 50, cardHeight: -12), 0)
    }

    func testTransactionRowWidthFollowsTheDocumentWidth() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let document = try String(contentsOf: root.appendingPathComponent("Sources/WalletUI/Loom/wallet.home.loom"), encoding: .utf8)
        XCTAssertTrue(document.contains("meta width = \(Int(walletHomeModalWidth))"))
        XCTAssertEqual(walletHomeRowWidth, walletHomeModalWidth - 40)
    }
}
