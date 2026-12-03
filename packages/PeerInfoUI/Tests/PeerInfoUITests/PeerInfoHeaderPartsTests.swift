import XCTest
@testable import PeerInfoUI
import LoomCore

// Legacy behaviour kept by the Loom profile header parts:
// - the gift tooltip is the legacy ShimmerTooltipView geometry: text + 11 pt each side, + 3 pt top and bottom, + the 7 pt arrow; it sits 3 pt above the anchor, centred on it, kept 10 pt inside the container
// - the photo cap record carries the size, the corner radius, the upload progress (nil when idle) and the picked photo name

final class PeerInfoHeaderPartsTests: XCTestCase {

    func testTooltipSizeAndPlacementMatchLegacy() {
        let size = PeerInfoTooltipLoomLibrary.size(text: NSSize(width: 80, height: 14))
        XCTAssertEqual(size, NSSize(width: 102, height: 27))
        let anchor = NSRect(x: 100, y: 200, width: 20, height: 20)
        let point = PeerInfoTooltipLoomLibrary.placement(size: size, anchor: anchor, containerWidth: 400, flipped: true)
        XCTAssertEqual(point.x, 59)
        XCTAssertEqual(point.y, 170)
        let clamped = PeerInfoTooltipLoomLibrary.placement(size: size, anchor: NSRect(x: 0, y: 200, width: 20, height: 20), containerWidth: 400, flipped: true)
        XCTAssertEqual(clamped.x, 10)
    }

    func testTooltipPathKeepsItsBoxPinned() {
        let size = NSSize(width: 102, height: 27)
        let svg = PeerInfoTooltipLoomLibrary.svg(PeerInfoTooltipLoomLibrary.outline(size: size, arrowX: 51), size: size)
        XCTAssertTrue(svg.hasPrefix("M0 0 L0 0 M102.000 27.000"))
        XCTAssertTrue(svg.hasSuffix("Z"))
    }

    func testPhotoCapRecord() {
        guard case let .record(idle) = PeerInfoPhotoEditLoomLibrary.record(dimension: 120, radius: 60, progress: nil, upload: nil) else { return XCTFail("record") }
        XCTAssertEqual(idle["size"]?.asDouble, 120)
        XCTAssertEqual(idle["progress"], .null)
        XCTAssertEqual(idle["upload"]?.asString, "")
        guard case let .record(uploading) = PeerInfoPhotoEditLoomLibrary.record(dimension: 120, radius: 40, progress: 0.5, upload: "peerActions:photo:upload:1") else { return XCTFail("record") }
        XCTAssertEqual(uploading["progress"]?.asDouble, 0.5)
        XCTAssertEqual(uploading["radius"]?.asDouble, 40)
    }

    func testActionsLayoutProfileConstantsMatchLegacy() {
        XCTAssertEqual(PeerInfoLoomActionsLayout.profileCircleSize, 54)
        XCTAssertEqual(PeerInfoLoomActionsLayout.profileHeight, 78)
    }

    func testProfileActionsRowLayoutMatchesLegacyAcrossWidthsAndCounts() {
        let circle: CGFloat = 54
        let widths: [CGFloat] = [240, 260, 280, 302, 340, 420, 600, 706, 900]
        for width in widths {
            let band = min(width, 706)
            let maxCount = min(5, max(1, Int((band - 32) / circle)))
            for count in 1...maxCount {
                let row = PeerInfoLoomActionsLayout.profileRow(bandWidth: band, count: count)
                let gaps = CGFloat(count - 1)
                let preferredGap: CGFloat = count <= 3 ? 42 : count == 4 ? 30 : 21
                let availableGap = (band - 32 - CGFloat(count) * circle) / max(1, gaps)
                let pitch = circle + min(preferredGap, max(0, availableGap))
                let expectedColumn = min(74, pitch)
                let expectedInset = pitch - expectedColumn
                let expectedWidth = expectedColumn * CGFloat(count) + gaps * expectedInset
                XCTAssertEqual(row.columnWidth, expectedColumn, accuracy: 0.001)
                XCTAssertEqual(row.inset, expectedInset, accuracy: 0.001)
                XCTAssertEqual(row.width, expectedWidth, accuracy: 0.001)
                XCTAssertGreaterThanOrEqual(row.columnWidth, circle)
                XCTAssertLessThanOrEqual(row.columnWidth, 74)
                let circleLeft = floor((row.columnWidth - circle) / 2)
                let firstCircleMinX = floor((width - row.width) / 2) + circleLeft
                let lastCircleMaxX = floor((width - row.width) / 2) + row.width - circleLeft
                XCTAssertGreaterThanOrEqual(firstCircleMinX, 15)
                XCTAssertLessThanOrEqual(lastCircleMaxX, width - 15)
            }
        }
    }
}
