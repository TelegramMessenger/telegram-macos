import XCTest
import Cocoa
import LottiePlayer
@testable import InlineStickerLayer

final class InlineStickerLayerLifecycleTests: XCTestCase {
    private func makeImage(red: CGFloat) -> CGImage {
        let context = CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        context.setFillColor(CGColor(red: red, green: 0.2, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return context.makeImage()!
    }

    private func makeAnimation(id: Int64, playPolicy: LottiePlayPolicy = .loop) -> LottieAnimation {
        return LottieAnimation(
            compressed: Data(),
            key: LottieAnimationEntryKey(key: .bundle("test-\(id)"), size: NSMakeSize(24, 24)),
            type: .lottie,
            cachePurpose: .none,
            playPolicy: playPolicy,
            maximumFps: 30
        )
    }

    private func pumpMainLoop() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    func testRepeatedApplyDoesNotLeakMultiTargetContextTokens() {
        let baseline = InlineStickerItemLayer.testCachedContextCount
        let animation = makeAnimation(id: 1001)
        do {
            let layer = InlineStickerItemLayer(testPlayPolicy: .loop, size: NSMakeSize(24, 24))
            layer.noDelayBeforeplay = true
            layer.isPlayable = true
            layer.testSetAnimation(animation, force: true)
            pumpMainLoop()
            XCTAssertEqual(InlineStickerItemLayer.testCachedContextCount, baseline + 1)

            layer.testSetAnimation(animation, force: true)
            pumpMainLoop()
            layer.testSetAnimation(animation, force: true)
            pumpMainLoop()
            layer.testSetAnimation(animation, force: true)
            pumpMainLoop()
            XCTAssertEqual(InlineStickerItemLayer.testCachedContextCount, baseline + 1)

            layer.isPlayable = false
            XCTAssertEqual(InlineStickerItemLayer.testCachedContextCount, baseline)
        }
        XCTAssertEqual(InlineStickerItemLayer.testCachedContextCount, baseline)
    }

    func testWindowDetachPreservesAnimationForSubsequentResume() {
        let baseline = InlineStickerItemLayer.testCachedContextCount
        let animation = makeAnimation(id: 1002)
        let layer = InlineStickerItemLayer(testPlayPolicy: .loop, size: NSMakeSize(24, 24))
        layer.noDelayBeforeplay = true
        layer.isPlayable = true
        layer.testSetAnimation(animation, force: true)
        pumpMainLoop()
        XCTAssertTrue(layer.testHasContextToken)

        layer.testHandleWindowDetachedFrame()
        XCTAssertFalse(layer.testHasContextToken)
        XCTAssertEqual(InlineStickerItemLayer.testCachedContextCount, baseline)
        XCTAssertTrue(layer.testHasAnimation)

        layer.isPlayable = false
        layer.isPlayable = true
        pumpMainLoop()
        XCTAssertTrue(layer.testHasContextToken)
        XCTAssertEqual(InlineStickerItemLayer.testCachedContextCount, baseline + 1)

        layer.isPlayable = false
        XCTAssertEqual(InlineStickerItemLayer.testCachedContextCount, baseline)
    }

    func testOnceEndKeepsFinalFrameInsteadOfSnappingToPreview() {
        let preview = makeImage(red: 1.0)
        let finalFrame = makeImage(red: 0.1)
        let layer = InlineStickerItemLayer(testPlayPolicy: .onceEnd, size: NSMakeSize(24, 24))
        layer.testPreview = preview
        layer.contents = finalFrame

        layer.testUpdateState(.finished)
        XCTAssertTrue((layer.contents as AnyObject?) === finalFrame)

        layer.testUpdateState(.stoped)
        XCTAssertTrue((layer.contents as AnyObject?) === preview)
    }

    func testLayerTakesTheStickerSizeNeverClipsAndReportsEachImage() {
        let layer = InlineStickerItemLayer(testPlayPolicy: .loop, size: CGSize(width: 24, height: 18))
        XCTAssertEqual(layer.frame, CGRect(x: 0, y: 0, width: 24, height: 18))
        layer.masksToBounds = true
        XCTAssertFalse(layer.masksToBounds)
        var reported: [CGImage] = []
        layer.contentDidUpdate = { reported.append($0) }
        let images = [makeImage(red: 1), makeImage(red: 0.5)]
        layer.contents = images[0]
        layer.contents = nil
        layer.contents = images[1]
        XCTAssertEqual(reported.count, 2)
        XCTAssertTrue(zip(reported, images).allSatisfy { $0 === $1 })
    }

    func testDeinitOffMainDispatchesContextRemovalToMainThread() {
        let baseline = InlineStickerItemLayer.testCachedContextCount
        let animation = makeAnimation(id: 1003)
        weak var weakLayer: InlineStickerItemLayer?
        let released = expectation(description: "released off main")
        do {
            let layer = InlineStickerItemLayer(testPlayPolicy: .loop, size: NSMakeSize(24, 24))
            weakLayer = layer
            layer.noDelayBeforeplay = true
            layer.isPlayable = true
            layer.testSetAnimation(animation, force: true)
            pumpMainLoop()
            XCTAssertEqual(InlineStickerItemLayer.testCachedContextCount, baseline + 1)

            DispatchQueue.global(qos: .utility).async {
                withExtendedLifetime(layer) {}
                DispatchQueue.global(qos: .utility).async {
                    released.fulfill()
                }
            }
        }
        wait(for: [released], timeout: 2)
        pumpMainLoop()
        XCTAssertNil(weakLayer)
        XCTAssertEqual(InlineStickerItemLayer.testCachedContextCount, baseline)
    }
}
