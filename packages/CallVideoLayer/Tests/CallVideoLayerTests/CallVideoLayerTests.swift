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

private enum PlainBackdrop {
    static func pixels(of picture: CallVideoBitmap) -> [UInt8] {
        let small = picture.bytes, size = (picture.width, picture.height)
        let reduced = each { x, y, channel in
            var sum = 0.0
            for tap in 0 ..< 16 {
                let across = (Double(x) + (Double(tap % 4) + 0.5) / 4) / 128 * Double(size.0), down = (Double(y) + (Double(tap / 4) + 0.5) / 4) / 128 * Double(size.1)
                add(small, size, across, down, channel, 1 / 16, &sum)
            }
            return sum
        }
        let wide = each { x, y, channel in blurred(reduced, channel) { (Double(x) + $0, Double(y)) } }
        let blur = each { x, y, channel in blurred(wide, channel) { (Double(x), Double(y) + $0) } }
        return each { x, y, channel in
            let color = (0 ..< 3).map { Double(blur[(y * 128 + x) * 4 + $0]) / 255 }, high = color.max() ?? 0, low = color.min() ?? 0
            let value = min(1, high * 0.7), chroma = high > 0 ? min(1, (high - low) / high * 1.3) : 0, distance = high > low ? (high - color[channel]) / (high - low) : 0
            return min(1, value * (1 - chroma * distance) + 0.2) * 255
        }
    }

    private static func each(_ make: (Int, Int, Int) -> Double) -> [UInt8] {
        (0 ..< 128 * 128 * 4).map { $0 % 4 == 3 ? 255 : UInt8(min(255, max(0, make($0 / 4 % 128, $0 / 512, $0 % 4).rounded()))) }
    }

    private static func blurred(_ pixels: [UInt8], _ channel: Int, _ place: (Double) -> (Double, Double)) -> Double {
        let taps = [(-5.227545617192816, 0.015167713616041436), (-3.3147990233346842, 0.10117053983645591), (-1.4174297935376852, 0.2894431725427234), (0.47225076494548685, 0.3570581167968804),
                    (2.364576440741639, 0.19014435646109845), (4.268941421369995, 0.0435647539906345), (6, 0.0034513467561660305)]
        var sum = 0.0
        for (offset, weight) in taps {
            let (x, y) = place(offset)
            add(pixels, (128, 128), x, y, channel, weight * 0.65, &sum)
        }
        return sum
    }

    private static func add(_ pixels: [UInt8], _ size: (Int, Int), _ x: Double, _ y: Double, _ channel: Int, _ weight: Double, _ sum: inout Double) {
        let left = (x - 0.5).rounded(.down), top = (y - 0.5).rounded(.down), across = x - 0.5 - left, down = y - 0.5 - top
        for corner in 0 ..< 4 {
            let row = min(size.1 - 1, max(0, Int(top) + corner / 2)), column = min(size.0 - 1, max(0, Int(left) + corner % 2))
            sum += Double(pixels[(row * size.0 + column) * 4 + channel]) * ((corner / 2 == 0 ? 1 - down : down) * (corner % 2 == 0 ? 1 - across : across) * weight)
        }
    }
}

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

    func testTheBackdropIsMadeOfTheSamplesOfTheMacShader() throws {
        for (width, height) in [(1, 1), (3, 200), (64, 36), (131, 77), (320, 180)] {
            let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: width, height: height)), chroma = layout.chroma.width * layout.chroma.height
            func noise(_ count: Int) -> [UInt8] { (0 ..< count).map { _ in .random(in: 0 ... 255) } }
            let pixels = CallVideoFrame.Pixels(y: noise(width * height), strideY: width, u: noise(chroma), strideU: layout.chroma.width, v: noise(chroma), strideV: layout.chroma.width)
            let picture = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma))?.bitmap(pixels))
            XCTAssertTrue(CallVideoBackdrop.pixels(of: picture) == PlainBackdrop.pixels(of: picture), "\(width)x\(height)")
        }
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
        let layer = try XCTUnwrap(slot.layer.sublayers?.compactMap { $0 as? SimpleLayer }.first { $0.contentsGravity == .resizeAspect })
        frames.putNext(frame(64, 36, turns: 1, mirrored: true, luma: { _, _ in 70 }))
        pump(until: { layer.contents != nil && layer.bounds.width == 80 })
        XCTAssertEqual(layer.bounds.size, CGSize(width: 80, height: 40))
        XCTAssertFalse(layer.affineTransform.isIdentity)
        video.isPaused = true
        XCTAssertTrue(pictures.isPaused)
    }

    private func pictureVideo(_ bounds: CGSize) -> (pictures: CallVideoPictures, video: PictureCallVideo, slot: LoomLayerHostSlot, frames: ValuePipe<CallPicture>, content: SimpleLayer, backdrop: SimpleLayer) {
        let frames = ValuePipe<CallPicture>()
        let pictures = CallVideoPictures(frames: frames.signal())
        let (video, slot) = PictureCallVideo.make(pictures)
        slot.resize(to: bounds, curve: nil)
        slot.setShown(true)
        let layers = slot.layer.sublayers?.compactMap { $0 as? SimpleLayer } ?? []
        return (pictures, video, slot, frames, layers.first { $0.contentsGravity == .resizeAspect }!, layers.first { $0.contentsGravity == .resize }!)
    }

    func testPicturesOfACallGetTheBackdropOfTheMacShaderWhereTheyLeaveTheViewEmpty() {
        let live = pictureVideo(CGSize(width: 64, height: 64))
        live.frames.putNext(frame(64, 36, luma: { _, _ in 235 }))
        pump(until: { live.backdrop.contents != nil })
        XCTAssertEqual(size(live.backdrop), [128, 128])
        XCTAssertEqual(pixel(live.backdrop, 64, 64), [120, 120, 120, 255])
        XCTAssertEqual(live.backdrop.opacity, 0.2)
        XCTAssertFalse(live.backdrop.isHidden)
        XCTAssertEqual(live.backdrop.bounds.height, 64)
        XCTAssertEqual(live.backdrop.bounds.width, 64 * 64 / 36, accuracy: 0.001)
        XCTAssertNotNil(live.content.contents)
    }

    func testTheBackdropOfAPictureHidesWhenThePictureCoversTheView() {
        let live = pictureVideo(CGSize(width: 64, height: 64))
        live.frames.putNext(frame(64, 64, luma: { _, _ in 100 }))
        pump(until: { live.content.contents != nil })
        XCTAssertTrue(live.backdrop.isHidden)
        XCTAssertNil(live.backdrop.contents, "nobody made a backdrop that cannot be seen")
        live.slot.resize(to: CGSize(width: 128, height: 64), curve: nil)
        XCTAssertFalse(live.backdrop.isHidden)
        XCTAssertEqual(live.backdrop.bounds.size, CGSize(width: 128, height: 128))
        pump(until: { live.backdrop.contents != nil })
        XCTAssertNotNil(live.backdrop.contents)
        live.video.setGravity(fills: true)
        XCTAssertTrue(live.backdrop.isHidden)
        XCTAssertEqual(live.content.contentsGravity, .resizeAspectFill)
        live.video.setGravity(fills: false)
        XCTAssertFalse(live.backdrop.isHidden)
    }

    func testTheBackdropOfATurnedPictureIsTurnedAndMirroredWithIt() {
        let live = pictureVideo(CGSize(width: 64, height: 64))
        live.frames.putNext(frame(16, 8, turns: 1, mirrored: true, luma: quadrants))
        pump(until: { live.backdrop.contents != nil && live.content.bounds.width == 64 })
        XCTAssertEqual(live.content.bounds.size, CGSize(width: 64, height: 64))
        XCTAssertEqual(live.backdrop.bounds.size, CGSize(width: 128, height: 64))
        XCTAssertEqual(live.backdrop.position, CGPoint(x: 32, y: 32))
        let (turned, plain) = (live.backdrop.affineTransform, live.content.affineTransform)
        XCTAssertEqual([turned.a, turned.b, turned.c, turned.d], [plain.a, plain.b, plain.c, plain.d])
        XCTAssertFalse(plain.isIdentity)
    }

    func testTwoViewsOfOneVideoAndItsOwnerAllHearOfAChangeOfTheMetrics() {
        let frames = ValuePipe<CallPicture>()
        let pictures = CallVideoPictures(frames: frames.signal())
        var heard = 0
        pictures.videoMetricsDidUpdate = { _ in heard += 1 }
        let views = (0 ..< 2).map { _ -> (LoomLayerHostSlot, SimpleLayer) in
            let (_, slot) = PictureCallVideo.make(pictures)
            slot.resize(to: CGSize(width: 40, height: 80), curve: nil)
            slot.setShown(true)
            return (slot, slot.layer.sublayers!.compactMap { $0 as? SimpleLayer }.first { $0.contentsGravity == .resizeAspect }!)
        }
        frames.putNext(frame(64, 36, turns: 1, luma: { _, _ in 70 }))
        pump(until: { views.allSatisfy { $0.1.bounds.width == 80 } })
        XCTAssertEqual(views.map { $0.1.bounds.size }, [CGSize(width: 80, height: 40), CGSize(width: 80, height: 40)])
        XCTAssertEqual(heard, 1)
    }

    func testAPictureThatNobodySeesTakesNoMoreFramesAfterTheFirstOne() {
        let live = pictureVideo(CGSize(width: 64, height: 64))
        live.frames.putNext(frame(64, 36, luma: { _, _ in 50 }))
        pump(until: { live.content.contents != nil })
        XCTAssertTrue(live.pictures.isWatched)
        live.slot.setShown(false)
        XCTAssertFalse(live.pictures.isWatched)
        live.slot.setShown(true)
        XCTAssertTrue(live.pictures.isWatched)
        let first = pixel(live.content, 0, 0)
        live.frames.putNext(frame(64, 36, luma: { _, _ in 200 }))
        pump(until: { pixel(live.content, 0, 0) != first })
        XCTAssertNotEqual(pixel(live.content, 0, 0), first)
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
        var attached = 0, finished = 0, resized = 0, folded = false, shown: [Bool] = []
        _ = window.unoccluded.start(next: { shown.append($0) })
        _ = window.open(content, source: nil, attach: { attached += 1; window.mount(content) }, completion: { finished += 1 })
        settle { finished == 1 }
        XCTAssertEqual([attached, finished], [1, 1])
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(content.window?.root.background, PlatformColor.black.cgColor)
        XCTAssertEqual(content.frame.size, CGSize(width: 720, height: 560))
        XCTAssertEqual(content.alphaValue, 1)
        let observation = window.observeResize { resized += 1 }
        window.setFrame(CGRect(x: 0, y: 0, width: 900, height: 600), display: true, animate: false)
        XCTAssertEqual(resized, 1)
        XCTAssertEqual(content.frame.size, CGSize(width: 900, height: 600))
        observation.cancel()
        XCTAssertNil(window.open(content, source: nil, attach: { attached += 1 }, completion: { finished += 1 }))
        XCTAssertEqual([attached, finished], [1, 2])
        window.fold(content, source: nil, completion: { folded = true })
        settle { folded }
        XCTAssertTrue(folded)
        XCTAssertEqual(shown, [false, true, false])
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
        let window = try XCTUnwrap(peerCallWindow(CGSize(width: 720, height: 560)) as? PortableCallWindow)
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
        XCTAssertTrue(window.isPinned)
        XCTAssertTrue(window.staysOnTop)
        window.styleForCall()
        XCTAssertFalse(window.isPinned)
        XCTAssertFalse(window.staysOnTop)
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
        var finished = false, gone = false
        _ = window.presentCall(CallWindowTransition.self, page, source: nil, completion: { finished = true })
        settle { finished }
        XCTAssertTrue(finished)
        XCTAssertTrue(page.view.window != nil)
        window.dismissCall(CallWindowTransition.self, page, source: nil, completion: { gone = true })
        settle { gone }
        XCTAssertFalse(window.isVisible)
        window.detachCall()
        XCTAssertNil(page.view.window)
    }

    func testACallGrowsOverItsOwnMonitorAndBack() {
        let usual = Platform.current, place = CGRect(x: 2000, y: 50, width: 720, height: 560), second = CGRect(x: 1920, y: 360, width: 1280, height: 720)
        let screens = [CGRect(x: 0, y: 0, width: 1920, height: 1080), second].map { PlatformScreen(displayID: nil, frame: $0, visibleFrame: $0, backingScaleFactor: 1) }
        Platform.install(Platform.headless(screens: PlatformScreensStore(initial: screens, readLayout: { screens }, readScreens: { $0 }, observeChanges: { _ in PlatformBlockObservation {} })))
        defer { Platform.install(usual) }
        let window = peerCallWindow(place.size)
        window.setFrame(place, display: false, animate: false)
        for frame in [CGRect(x: 1920, y: 0, width: 1280, height: 720), place] {
            window.performZoom(nil)
            XCTAssertEqual(window.frame, frame)
        }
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
