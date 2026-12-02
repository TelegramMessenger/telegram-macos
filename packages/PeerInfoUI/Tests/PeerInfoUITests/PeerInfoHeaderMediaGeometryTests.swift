import AppKit
import XCTest
@testable import PeerInfoUI

final class PeerInfoHeaderMediaGeometryTests: XCTestCase {
    func testCollapsedAvatarUsesBackingPixelsAndKeepsTheVideoInsideTheRing() {
        let geometry = PeerInfoHeaderMediaGeometry(size: CGSize(width: 465.5, height: 300), scale: 2, insetTop: 8, profile: true,
                                                   collapsedTop: 20, photoSize: 120, photoDimension: 120, expandedHeight: nil, hasStory: true)
        XCTAssertEqual(geometry.avatar, CGRect(x: 172.5, y: 20, width: 120, height: 120))
        XCTAssertEqual(geometry.avatar, geometry.collapsedAvatar)
        XCTAssertEqual(geometry.video, CGRect(x: 3, y: 3, width: 114, height: 114))
        XCTAssertEqual(geometry.gifts, CGRect(x: 0, y: 0, width: 465.5, height: 300))
        XCTAssertEqual(geometry.background.minY, -8)
    }

    func testExpandedPhotoKeepsItsBlurTailAndTheCollapsedTransitionFrame() {
        let geometry = PeerInfoHeaderMediaGeometry(size: CGSize(width: 600, height: 560), scale: 1, insetTop: 0, profile: true,
                                                   collapsedTop: 20, photoSize: 120, photoDimension: 120, expandedHeight: 400, hasStory: false)
        XCTAssertEqual(geometry.avatar, CGRect(x: 0, y: 0, width: 600, height: expandedPhotoBlurHeight(for: 400)))
        XCTAssertEqual(geometry.collapsedAvatar, CGRect(x: 240, y: 20, width: 120, height: 120))
        XCTAssertEqual(geometry.video, CGRect(x: 0, y: 0, width: 120, height: 120))
    }

    func testGradientSamplerMatchesTheStopsAndClampsToTheEdge() {
        let start = NSColor(srgbRed: 0.3, green: 0.4, blue: 0.7, alpha: 1)
        let edge = NSColor(srgbRed: 0.2, green: 0.3, blue: 0.6, alpha: 1)
        let palette = PeerInfoHeaderPalette(gradient: [start, edge])
        XCTAssertEqual(palette.color(at: -10), palette.stops.top)
        XCTAssertEqual(palette.color(at: 306), palette.stops.middle)
        XCTAssertEqual(palette.color(at: 437), palette.stops.edge)
        XCTAssertEqual(palette.color(at: 900), palette.stops.edge)
    }
}
