import XCTest
import CallParts
import LoomCore
import LoomNavigation
import LoomSignalBridge
import LoomUI
import PlatformServices
import SwiftSignalKit
@testable import CallVideoLayer

private func pump(until ready: () -> Bool = { false }, _ seconds: Double = 2) {
    let end = Date().addingTimeInterval(seconds)
    while !ready() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}

private func frame(_ width: Int, _ height: Int, turns: Int = 0, mirrored: Bool = false, luma: (Int, Int) -> UInt8) -> CallPicture {
    let chroma = (width + 1) / 2 * ((height + 1) / 2)
    var y = [UInt8](repeating: 0, count: width * height)
    for row in 0 ..< height { for column in 0 ..< width { y[row * width + column] = luma(column, row) } }
    let planes = CallPicture.Planes(width: width, height: height, y: Data(y), strideY: width, u: Data(repeating: 128, count: chroma), strideU: (width + 1) / 2,
                                    v: Data(repeating: 128, count: chroma), strideV: (width + 1) / 2)
    return CallPicture(pixels: .planes(planes), turns: turns, isMirroredHorizontally: mirrored)
}

private func pixel(_ layer: SimpleLayer, _ x: Int, _ y: Int) -> [Int]? {
    guard let image = layer.contents as? LoomPixelImage else { return nil }
    let at = y * image.bytesPerRow + x * 4
    return (0 ..< 4).map { Int(image.pixels[at + $0]) }
}

private func size(_ layer: SimpleLayer) -> [Int] {
    guard let image = layer.contents as? LoomPixelImage else { return [] }
    return [image.width, image.height]
}

private func quadrants(_ x: Int, _ y: Int) -> UInt8 { [40, 90, 150, 220][(y < 4 ? 0 : 2) + (x < 8 ? 0 : 1)] }

final class CallVideoLayerTests: XCTestCase {
    private func shown(_ picture: CallPicture, in bounds: CGSize = CGSize(width: 64, height: 64)) -> (video: MetalCallVideo, frames: ValuePipe<CallPicture>) {
        let frames = ValuePipe<CallPicture>()
        let video = MetalVideoMakeVideo(videoSource: MetalVideoMakeSource(videoStreamSignal: frames.signal()))
        video.resize(to: bounds, curve: nil)
        video.setShown(true)
        frames.putNext(picture)
        pump(until: { video.layers.content.contents != nil })
        return (video, frames)
    }

    func testATurnedAndMirroredFrameIsDrawnByTheRuleOfTheMacShader() throws {
        let video = shown(frame(16, 8, turns: 1, mirrored: true, luma: quadrants)).video
        XCTAssertEqual(size(video.layers.content), [8, 16])
        XCTAssertEqual(video.videoMetrics?.turns, 1)
        XCTAssertEqual(video.videoMetrics?.displayResolution, CGSize(width: 8, height: 16))
        let angle = -(video.videoMetrics?.rotationAngle ?? 0)
        for (column, row) in [(1, 3), (6, 3), (1, 12), (6, 12)] {
            let quad = (x: (Float(column) + 0.5) / 8 - 0.5, y: 1 - (Float(row) + 0.5) / 16 - 0.5)
            let turned = (x: quad.x * cos(angle) + quad.y * sin(angle) + 0.5, y: -quad.x * sin(angle) + quad.y * cos(angle) + 0.5)
            let uv = (x: 1 - turned.x, y: 1 - turned.y)
            let luma = Int(quadrants(Int(uv.x * 16), Int(uv.y * 8)))
            XCTAssertEqual(pixel(video.layers.content, column, row)?[1], luma - 1, "at \(column), \(row)")
        }
    }

    func testTheBackdropIsTheBlurredPictureOfTheMacShader() throws {
        let video = shown(frame(64, 36, luma: { _, _ in 235 })).video
        XCTAssertEqual(size(video.layers.backdrop), [128, 128])
        XCTAssertEqual(pixel(video.layers.backdrop, 64, 64), [120, 120, 120, 255])
        XCTAssertEqual(video.layers.backdrop.opacity, 0.2)
        XCTAssertFalse(video.layers.backdrop.isHidden)
        XCTAssertEqual(video.layers.backdrop.frame.height, 64)
        XCTAssertEqual(video.layers.backdrop.frame.width, 64 * 64 / 36, accuracy: 0.001)
    }

    func testTheBackdropOfATurnedFrameIsTurnedWithIt() throws {
        let video = shown(frame(16, 8, turns: 1, mirrored: true, luma: quadrants)).video
        let corners = [(2, 2), (125, 2), (2, 125), (125, 125)]
        let backdrop = corners.map { pixel(video.layers.backdrop, $0.0, $0.1)?[1] ?? 0 }
        let picture = [(1, 2), (6, 2), (1, 13), (6, 13)].map { pixel(video.layers.content, $0.0, $0.1)?[1] ?? 0 }
        XCTAssertEqual(backdrop.indices.sorted { backdrop[$0] < backdrop[$1] }, picture.indices.sorted { picture[$0] < picture[$1] })
    }

    func testTheBackdropHidesWhenThePictureCoversTheView() {
        let video = shown(frame(64, 64, luma: { _, _ in 100 })).video
        XCTAssertTrue(video.layers.backdrop.isHidden)
        video.resize(to: CGSize(width: 128, height: 64), curve: nil)
        XCTAssertFalse(video.layers.backdrop.isHidden)
        XCTAssertEqual(video.layers.backdrop.frame, CGRect(x: 0, y: -32, width: 128, height: 128))
        video.setGravity(fills: true)
        XCTAssertTrue(video.layers.backdrop.isHidden)
        XCTAssertEqual(video.layers.content.contentsGravity, .resizeAspectFill)
    }

    func testAPausedOrCoveredVideoTakesNoFramesAndCatchesUpAfterwards() {
        let (video, frames) = shown(frame(64, 36, luma: { _, _ in 50 }))
        let first = pixel(video.layers.content, 0, 0)
        video.isPaused = true
        frames.putNext(frame(64, 36, luma: { _, _ in 200 }))
        pump(0.3)
        XCTAssertEqual(pixel(video.layers.content, 0, 0), first)
        video.isPaused = false
        frames.putNext(frame(64, 36, luma: { _, _ in 200 }))
        pump(until: { pixel(video.layers.content, 0, 0) != first })
        XCTAssertEqual(pixel(video.layers.content, 0, 0)?[1], 199)
        video.video = nil
        XCTAssertNil(video.layers.content.contents)
        XCTAssertNil(video.videoMetrics)
        XCTAssertTrue(video.layers.backdrop.isHidden)
    }

    func testTheDocumentShowsTheVideoLayerItsCallerSizes() {
        let video = MetalCallVideo()
        let view = MetalVideoMakeView(video)
        XCTAssertTrue(view.passesThroughNonInteractive)
    }

    func testPicturesOfACallAreTurnedAndMirroredInTheirSlot() throws {
        let frames = ValuePipe<CallPicture>()
        let pictures = CallVideoPictures(frames: frames.signal())
        let (video, slot) = PictureCallVideo.make(pictures)
        slot.resize(to: CGSize(width: 40, height: 80), curve: nil)
        let layer = try XCTUnwrap(slot.layer.sublayers?.first as? SimpleLayer)
        frames.putNext(frame(64, 36, turns: 1, mirrored: true, luma: { _, _ in 70 }))
        pump(until: { layer.contents != nil && layer.bounds.width == 80 })
        XCTAssertEqual(layer.bounds.size, CGSize(width: 80, height: 40))
        XCTAssertFalse(layer.affineTransform.isIdentity)
        video.isPaused = true
        XCTAssertTrue(pictures.isPaused)
    }

    func testTheWindowFlightHasItsDocumentAndTheRulesOfTheMac() {
        XCTAssertNotNil(CallWindowTransition.document)
        XCTAssertTrue(CallWindowTransition.fits(CGSize(width: 200, height: 120)))
        XCTAssertFalse(CallWindowTransition.fits(CGSize(width: 201, height: 120)))
        XCTAssertEqual(CallWindowTransition.local(CGRect(x: 10, y: 20, width: 30, height: 40), in: CGRect(x: 0, y: 0, width: 100, height: 100)), [10, 40, 30, 40])
        XCTAssertEqual(CallWindowTransition.hex(PlatformColor.black), "#000000ff")
    }

    private func settle(_ until: () -> Bool) {
        for _ in 0 ..< 100 where !until() {
            LoomHostMotion.advance(to: LoomHostMotion.now() + 1)
            pump(0.01)
        }
    }

    func testACallWindowOpensMountsAndFoldsItsContent() {
        let window = peerCallWindow(CGSize(width: 720, height: 560))
        XCTAssertEqual(window.frame.size, CGSize(width: 720, height: 560))
        XCTAssertEqual(window.minSize, CGSize(width: 720, height: 560))
        XCTAssertFalse(window.isVisible)
        let content = LoomHostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        var attached = 0, finished = 0, resized = 0
        _ = window.open(content, source: nil, attach: { attached += 1; window.mount(content) }, completion: { finished += 1 })
        settle { finished == 1 }
        XCTAssertEqual([attached, finished], [1, 1])
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(content.window != nil)
        XCTAssertEqual(content.frame.size, CGSize(width: 720, height: 560))
        XCTAssertEqual(content.alphaValue, 1)
        let observation = window.observeResize { resized += 1 }
        window.setFrame(CGRect(x: 0, y: 0, width: 900, height: 600), display: true, animate: false)
        XCTAssertEqual(resized, 1)
        XCTAssertEqual(content.frame.size, CGSize(width: 900, height: 600))
        observation.cancel()
        XCTAssertNil(window.open(content, source: nil, attach: { attached += 1 }, completion: { finished += 1 }))
        XCTAssertEqual([attached, finished], [1, 2])
        var folded = false
        window.fold(content, source: nil, completion: { folded = true })
        settle { folded }
        XCTAssertTrue(folded)
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(content.alphaValue, 1)
    }

    func testACancelledOpeningDoesNotComplete() {
        let window = peerCallWindow(CGSize(width: 380, height: 600))
        let content = LoomHostView(frame: .zero)
        var finished = false
        let transition = window.open(content, source: nil, attach: { window.mount(content) }, completion: { finished = true })
        transition?.cancel()
        settle { false }
        XCTAssertFalse(finished)
        XCTAssertEqual(content.alphaValue, 1)
    }

    func testACallWindowKeepsTheRulesOfFullScreenZoomAndChildren() throws {
        let window = peerCallWindow(CGSize(width: 720, height: 560))
        window.comeForward()
        var full: [Bool] = []
        let watching = window.fullScreen.start(next: { full.append($0) })
        defer { watching.dispose() }
        var left = 0
        window.toggleFullScreen(nil)
        window.afterFullScreen { left += 1 }
        XCTAssertEqual(left, 1)
        XCTAssertEqual(full, [false, true, false])
        window.afterFullScreen { left += 1 }
        XCTAssertEqual(left, 1)
        window.toggleFullScreen(nil)
        XCTAssertEqual(left, 2)
        window.isPinned = true
        window.styleForCall()
        XCTAssertFalse(window.isPinned)
        let overlay = window.makeOverlay(LoomHostView(frame: .zero), size: CGSize(width: 100, height: 50))
        XCTAssertFalse(overlay.isVisible)
        window.attach(overlay)
        XCTAssertTrue(overlay.isVisible)
        window.orderOut(nil)
        XCTAssertFalse(overlay.isVisible)
        window.detach(overlay)
        window.comeForward()
        XCTAssertFalse(overlay.isVisible)
    }

    func testTheWindowHostsAPageOfACall() {
        let window = peerCallWindow(CGSize(width: 720, height: 560))
        let page = LoomScreenHost(frame: CGRect(x: 0, y: 0, width: 720, height: 560))
        window.comeForward()
        var finished = false
        _ = window.presentCall(CallWindowTransition.self, page, source: nil, completion: { finished = true })
        settle { finished }
        XCTAssertTrue(finished)
        XCTAssertTrue(page.view.window != nil)
        var gone = false
        window.dismissCall(CallWindowTransition.self, page, source: nil, completion: { gone = true })
        settle { gone }
        XCTAssertFalse(window.isVisible)
        window.detachCall()
        XCTAssertNil(page.view.window)
    }

    func testABrowserReportsTheSizeOfItsPage() {
        let window = peerCallWindow(CGSize(width: 720, height: 560))
        let browser = window.makeBrowser(CGRect(x: 0, y: 0, width: 400, height: 300))
        let content = LoomHostView(frame: .zero)
        var sizes: [CGSize] = []
        browser.host(content) { sizes.append($0) }
        browser.setFrame(CGRect(x: 0, y: 0, width: 500, height: 300), display: true, animate: false)
        XCTAssertEqual(sizes.last, CGSize(width: 500, height: 300))
        XCTAssertEqual(sizes.first, CGSize(width: 400, height: 300))
    }
}
