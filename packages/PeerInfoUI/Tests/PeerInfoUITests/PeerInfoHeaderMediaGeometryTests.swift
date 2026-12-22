import Colors; import PlatformServices
import AppKit
import TelegramTheme
import XCTest
@testable import PeerInfoUI

final class PeerInfoHeaderMediaGeometryTests: XCTestCase {
    func testRowPresetsRetainInsetsAndPosition() {
        UITestBootstrap.install()
        let cases: [(PeerInfoViewType, PeerInfoRowPosition)] = [
            (.firstItem, .first), (.innerItem, .inner), (.lastItem, .last), (.singleItem, .single)
        ]
        let custom = PlatformEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)
        for (row, position) in cases {
            XCTAssertEqual(row.position, position)
            XCTAssertTrue(row.innerInset == PlatformEdgeInsets(top: 12, left: 14, bottom: 12, right: 14))
            XCTAssertEqual(row.withUpdatedInsets(custom), .modern(position: position, insets: custom))
        }
        XCTAssertEqual(PeerInfoViewType.legacy.position, .single)
        XCTAssertEqual(PeerInfoViewType.legacy.documentPosition, .string("legacy"))
        XCTAssertEqual(PeerInfoViewType.legacy.rowBackground, theme.colors.background)
        XCTAssertEqual(PeerInfoViewType.legacy.withUpdatedInsets(custom), .legacy)
    }

    func testMaterialBlendsKeepGenericRGBPrecision() {
        UITestBootstrap.install()
        let edge = PlatformColor(red: 0.2, green: 0.3, blue: 0.6, alpha: 1)
        let appearance = PeerInfoCardAppearance(edge: edge)
        XCTAssertEqual(appearance.mediaRowTheme.grayForeground, appearance.fill.blended(withFraction: 0.1, of: .white))
        let backdrop = PeerInfoBackdrop(frame: .zero)
        backdrop.gradient = [edge]
        XCTAssertEqual(backdrop.profileGradientColor(at: 437, sample: "sampleLight"), edge.blended(withFraction: 0.3, of: .white))
        XCTAssertEqual(backdrop.profileGradientColor(at: 437, sample: "sampleCard"), appearance.fill)
    }

    func testGradientSamplerMatchesTheStopsAndClampsToTheEdge() {
        UITestBootstrap.install()
        let start = PlatformColor(red: 0.3, green: 0.4, blue: 0.7, alpha: 1)
        let edge = PlatformColor(red: 0.2, green: 0.3, blue: 0.6, alpha: 1)
        let backdrop = PeerInfoBackdrop(frame: .zero)
        backdrop.gradient = [start, edge]
        XCTAssertEqual(backdrop.hexStops.map { $0.uppercased() }, ["#465DA3FF", "#38519CFF", "#334D99FF"])
        XCTAssertEqual(backdrop.profileGradientColor(at: -10), backdrop.profileGradientColor(at: 0))
        XCTAssertEqual(backdrop.profileGradientColor(at: 306).redComponent, 0.218625, accuracy: 0.000001)
        XCTAssertEqual(backdrop.profileGradientColor(at: 437), edge)
        XCTAssertEqual(backdrop.profileGradientColor(at: 900), edge)
    }
}
