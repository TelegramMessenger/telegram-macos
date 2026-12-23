import XCTest
import AppKit
@testable import AIAssistantUI

final class AIDuckFrostTests: XCTestCase {
    override func setUp() {
        _ = NSApplication.shared
    }

    private func still(inset: Int) -> CGImage {
        let side = 64
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2))
        return context.makeImage()!
    }

    private func makeView(stills: [AIDuckPose: CGImage]) -> AIDuckFrost {
        let view = AIDuckFrost(size: CGSize(width: 32, height: 32))
        view.stillSource = { _, pose in
            return stills[pose]
        }
        return view
    }

    private func settle(_ view: AIDuckFrost) {
        let deadline = Date().addingTimeInterval(10)
        while view.pending != nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(view.pending)
    }

    func testMaskIsBuiltAwayFromTheCallerAndShownWhenReady() {
        let view = makeView(stills: [.rest: still(inset: 8)])
        view.update(style: .blue, pose: .rest, mirrored: false)
        XCTAssertNotNil(view.pending)
        XCTAssertNil(view.mask)
        XCTAssertTrue(view.isHidden)
        settle(view)
        XCTAssertNotNil(view.mask)
        XCTAssertFalse(view.isHidden)
        XCTAssertTrue(view.imageName.hasPrefix(AIDuckFrost.imagePrefix))
        XCTAssertTrue(view.image(named: view.imageName) === view.mask)
    }

    func testPreviousMaskStaysVisibleUntilTheNextPoseIsReady() {
        let view = makeView(stills: [.rest: still(inset: 8), .laptop: still(inset: 16)])
        view.update(style: .blue, pose: .rest, mirrored: false)
        settle(view)
        let first = view.mask
        XCTAssertNotNil(first)
        view.update(style: .blue, pose: .laptop, mirrored: false)
        XCTAssertNotNil(view.pending)
        XCTAssertTrue(view.mask === first)
        XCTAssertFalse(view.isHidden)
        settle(view)
        XCTAssertNotNil(view.mask)
        XCTAssertFalse(view.mask === first)
        XCTAssertFalse(view.isHidden)
    }

    func testTurningTheDuckMirrorsTheAppliedMaskAtOnce() {
        let asymmetric: CGImage = {
            let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 4, y: 8, width: 36, height: 48))
            context.fill(CGRect(x: 40, y: 30, width: 14, height: 10))
            return context.makeImage()!
        }()
        let view = makeView(stills: [.rest: asymmetric])
        view.update(style: .blue, pose: .rest, mirrored: false)
        settle(view)
        view.update(style: .blue, pose: .rest, mirrored: true)
        XCTAssertNil(view.pending)
        XCTAssertFalse(view.isHidden)
        let shown = view.mask
        let expected = AIDuckFrost.mask(asymmetric, size: CGSize(width: 32, height: 32), mirrored: true)
        XCTAssertNotNil(shown)
        XCTAssertNotNil(expected)
        if let shown, let expected {
            XCTAssertEqual(shown.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
        }
        view.update(style: .blue, pose: .rest, mirrored: false)
        XCTAssertNil(view.pending)
        let back = view.mask
        let original = AIDuckFrost.mask(asymmetric, size: CGSize(width: 32, height: 32), mirrored: false)
        if let back, let original {
            XCTAssertEqual(back.dataProvider?.data as Data?, original.dataProvider?.data as Data?)
        }
    }

    func testAppliedMaskIsNotRebuiltForTheSameRequest() {
        let view = makeView(stills: [.rest: still(inset: 8)])
        view.update(style: .clear, pose: .rest, mirrored: true)
        settle(view)
        let first = view.mask
        view.update(style: .clear, pose: .rest, mirrored: true)
        XCTAssertNil(view.pending)
        XCTAssertTrue(view.mask === first)
        XCTAssertFalse(view.isHidden)
    }

    func testStaleMaskIsDroppedWhenFrostIsNoLongerUsed() {
        let view = makeView(stills: [.rest: still(inset: 8)])
        view.update(style: .blue, pose: .rest, mirrored: false)
        XCTAssertNotNil(view.pending)
        view.update(style: .yellow, pose: .rest, mirrored: false)
        XCTAssertNil(view.pending)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertNil(view.mask)
        XCTAssertTrue(view.isHidden)
        XCTAssertEqual(view.imageName, "")
    }

    func testMissingStillHidesTheFrost() {
        let view = makeView(stills: [:])
        view.update(style: .blue, pose: .laptop, mirrored: false)
        XCTAssertNil(view.pending)
        XCTAssertTrue(view.isHidden)
    }
}
