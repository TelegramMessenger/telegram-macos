import XCTest
import AppKit
@testable import AIAssistantUI

final class AIDuckFrostViewTests: XCTestCase {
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

    private func makeView(stills: [AIDuckPose: CGImage]) -> AIDuckFrostView {
        let view = AIDuckFrostView(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        view.stillSource = { _, pose in
            return stills[pose]
        }
        return view
    }

    private func settle(_ view: AIDuckFrostView) {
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
        XCTAssertNil(view.maskImage)
        XCTAssertTrue(view.isHidden)
        settle(view)
        XCTAssertNotNil(view.maskImage)
        XCTAssertFalse(view.isHidden)
        XCTAssertEqual(view.maskImage?.size, NSSize(width: 32, height: 32))
    }

    func testPreviousMaskStaysVisibleUntilTheNextPoseIsReady() {
        let view = makeView(stills: [.rest: still(inset: 8), .laptop: still(inset: 16)])
        view.update(style: .blue, pose: .rest, mirrored: false)
        settle(view)
        let first = view.maskImage
        XCTAssertNotNil(first)
        view.update(style: .blue, pose: .laptop, mirrored: false)
        XCTAssertNotNil(view.pending)
        XCTAssertTrue(view.maskImage === first)
        XCTAssertFalse(view.isHidden)
        settle(view)
        XCTAssertNotNil(view.maskImage)
        XCTAssertFalse(view.maskImage === first)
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
        let shown = view.maskImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let expected = AIDuckFrostView.mask(asymmetric, size: NSSize(width: 32, height: 32), mirrored: true)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        XCTAssertNotNil(shown)
        XCTAssertNotNil(expected)
        if let shown, let expected {
            XCTAssertEqual(AIDuckFrostView.alpha(of: shown), AIDuckFrostView.alpha(of: expected))
        }
        view.update(style: .blue, pose: .rest, mirrored: false)
        XCTAssertNil(view.pending)
        let back = view.maskImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let original = AIDuckFrostView.mask(asymmetric, size: NSSize(width: 32, height: 32), mirrored: false)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        if let back, let original {
            XCTAssertEqual(AIDuckFrostView.alpha(of: back), AIDuckFrostView.alpha(of: original))
        }
    }

    func testAppliedMaskIsNotRebuiltForTheSameRequest() {
        let view = makeView(stills: [.rest: still(inset: 8)])
        view.update(style: .clear, pose: .rest, mirrored: true)
        settle(view)
        let first = view.maskImage
        view.update(style: .clear, pose: .rest, mirrored: true)
        XCTAssertNil(view.pending)
        XCTAssertTrue(view.maskImage === first)
        XCTAssertFalse(view.isHidden)
    }

    func testStaleMaskIsDroppedWhenFrostIsNoLongerUsed() {
        let view = makeView(stills: [.rest: still(inset: 8)])
        view.update(style: .blue, pose: .rest, mirrored: false)
        XCTAssertNotNil(view.pending)
        view.update(style: .yellow, pose: .rest, mirrored: false)
        XCTAssertNil(view.pending)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertNil(view.maskImage)
        XCTAssertTrue(view.isHidden)
    }

    func testMissingStillHidesTheFrost() {
        let view = makeView(stills: [:])
        view.update(style: .blue, pose: .laptop, mirrored: false)
        XCTAssertNil(view.pending)
        XCTAssertTrue(view.isHidden)
    }
}
