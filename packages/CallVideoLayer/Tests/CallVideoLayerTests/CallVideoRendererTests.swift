import XCTest
import PlatformServices
@testable import CallVideoLayer

final class CallVideoRendererTests: XCTestCase {
    private let layout = CallVideoFrame.PixelLayout.bgra(.init(width: 3, height: 2))
    private let pixels = CallVideoFrame.Pixels.bgra([
        20, 10, 1, 0, 20, 10, 2, 0, 20, 10, 3, 0, 99,
        20, 10, 4, 0, 20, 10, 5, 0, 20, 10, 6, 0
    ], stride: 13)

    func testPaddedBGRA() throws {
        let expected: [[UInt8]] = [[1,2,3,4,5,6], [4,1,5,2,6,3], [6,5,4,3,2,1], [3,6,2,5,1,4]]
        for (turn, red) in expected.enumerated() {
            let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout, rotationAngle: Float.pi * Float(turn) / 2))
            let image = try XCTUnwrap(frame.render(pixels))
            XCTAssertEqual(image.width, turn.isMultiple(of: 2) ? 3 : 2)
            XCTAssertEqual(image.pixels?.premultipliedRGBA, Data(red.flatMap { [$0, 10, 20, 255] }))
        }
        let mirrored = try XCTUnwrap(CallVideoFrame(pixelLayout: layout, rotationAngle: .pi / 2, mirrorDirection: .horizontal))
        XCTAssertEqual(mirrored.render(pixels)?.pixels?.premultipliedRGBA, Data([6,3,5,2,4,1].flatMap { [UInt8($0), 10, 20, 255] }))
    }

    func testOddNV12() throws {
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: .init(width: 3, height: 1), uv: .init(width: 2, height: 1))))
        let image = frame.render(.nv12(y: [76, 76, 29], strideY: 3, uv: [84, 255, 255, 107], strideUV: 4))
        XCTAssertEqual(image?.pixels?.premultipliedRGBA, Data([255,0,0,255, 255,0,0,255, 0,0,255,255]))
        XCTAssertNil(frame.render(.nv12(y: [76, 76, 29], strideY: 3, uv: [84, 255, 255], strideUV: 4)))
        XCTAssertNil(frame.render(pixels))
        XCTAssertNil(CallVideoFrame(pixelLayout: .bgra(.init(width: .max, height: 1)))?.render(pixels))
        XCTAssertNil(CallVideoFrame(pixelLayout: layout, rotationAngle: .nan)?.render(pixels))
    }

    func testPaddedI420MatchesNV12() throws {
        let layout = CallVideoFrame.PixelLayout.biPlanar(y: .init(width: 3, height: 3), uv: .init(width: 2, height: 2))
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout, rotationAngle: .pi / 2, mirrorDirection: .vertical))
        let y: [UInt8] = [76, 76, 29, 0, 76, 76, 29, 0, 100, 120, 140]
        let u: [UInt8] = [84, 255, 0, 128, 60]
        let v: [UInt8] = [255, 107, 0, 0, 128, 30]
        let reference = try XCTUnwrap(frame.render(.nv12(y: y, strideY: 4, uv: [84, 255, 255, 107, 128, 128, 60, 30], strideUV: 4)))
        let image = try XCTUnwrap(frame.render(.i420(y: y, strideY: 4, u: u, strideU: 3, v: v, strideV: 4)))
        XCTAssertEqual(image.pixels, reference.pixels)
        XCTAssertNil(frame.render(.i420(y: y, strideY: 4, u: u, strideU: 1, v: v, strideV: 4)))
        XCTAssertNil(frame.render(.i420(y: y, strideY: 4, u: u, strideU: 3, v: Array(v.dropLast()), strideV: 4)))
    }

    func testViewportFitsAndCropsAfterRotation() throws {
        XCTAssertNil(CallVideoViewport(width: Int.max, height: 2, gravity: .aspectFit))
        XCTAssertNil(CallVideoViewport(width: 1, height: 0, gravity: .aspectFill))
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout, rotationAngle: .pi / 2))
        let image = try XCTUnwrap(frame.render(pixels))
        let fit = try XCTUnwrap(CallVideoViewport(width: 4, height: 3, gravity: .aspectFit))
        let fill = try XCTUnwrap(CallVideoViewport(width: 2, height: 1, gravity: .aspectFill))
        let fitted = try XCTUnwrap(fit.render(image)?.pixels?.premultipliedRGBA)
        XCTAssertEqual(stride(from: 0, to: fitted.count, by: 4).map { fitted[$0] }, [0,4,1,0,0,5,2,0,0,6,3,0])
        XCTAssertEqual(fill.render(image)?.pixels?.premultipliedRGBA, Data([5,10,20,255,2,10,20,255]))
    }

    func testMoveInsideMetricsCallbackPresentsOnce() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        let first = NSObject(), second = NSObject()
        windows.update(first) { $0.isVisible = true }
        windows.update(second) { $0.isVisible = true }
        var frames = 0, callbacks = 0
        let video = CallVideoWindow(window: first) { XCTAssertNil($0) }
        video.firstFrameRendered = { callbacks += 1 }
        video.videoMetricsDidUpdate = { [weak video] _ in
            video?.move(to: second) { if $0 != nil { frames += 1 } }
        }
        video.display(try XCTUnwrap(CallVideoFrame(pixelLayout: layout)), pixels: pixels)
        XCTAssertEqual(frames, 1)
        XCTAssertEqual(callbacks, 1)
    }

    func testMoveBetweenWindowsAndResizeWhilePaused() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        let main = NSObject(), mini = NSObject()
        windows.update(main) { $0.isVisible = true }
        windows.update(mini) { $0.isVisible = true }
        var starts = 0, stops = 0
        var images: [Int?] = []
        let video = CallVideoWindow(window: main, subscribe: { _ in
            starts += 1
            return { stops += 1 }
        }) { images.append($0?.width) }
        video.display(try XCTUnwrap(CallVideoFrame(pixelLayout: layout)), pixels: pixels)
        let small = try XCTUnwrap(CallVideoViewport(width: 2, height: 2, gravity: .aspectFill))
        video.move(to: mini, viewport: small) { images.append($0?.width) }
        windows.close(main)
        XCTAssertEqual(images, [3, nil, 2])
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 0)
        video.isPaused = true
        video.resize(to: nil)
        video.resize(to: nil)
        XCTAssertEqual(images, [3, nil, 2, 3])
        let hidden = NSObject()
        video.move(to: hidden) { images.append($0?.width) }
        video.isPaused = false
        XCTAssertEqual(starts, 1)
        windows.update(hidden) { $0.isVisible = true }
        XCTAssertEqual(starts, 2)
        windows.close(hidden)
        XCTAssertEqual(images, [3, nil, 2, 3, nil, 3, nil])
        XCTAssertEqual(stops, 2)
        XCTAssertEqual(windows.observationCount, 0)
    }

    func testOrphanedWindowReleasesStreamOnNextFrame() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        var window: NSObject? = NSObject()
        weak var owner = window
        var push: ((CallVideoFrame, CallVideoFrame.Pixels) -> Void)?
        var stops = 0
        var cleared = 0
        let video = CallVideoWindow(window: try XCTUnwrap(window), subscribe: { send in
            push = send
            return { stops += 1 }
        }) { if $0 == nil { cleared += 1 } }
        windows.update(try XCTUnwrap(window)) { $0.isVisible = true }
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout))
        push?(frame, pixels)
        XCTAssertNotNil(video.videoMetrics)
        window = nil
        XCTAssertNil(owner)
        push?(frame, pixels)
        push?(frame, pixels)
        XCTAssertNil(video.videoMetrics)
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(cleared, 1)
        XCTAssertEqual(windows.observationCount, 0)
    }

    func testSuspendedSourceCannotDeliverAfterResume() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        let window = NSObject()
        var updates: [(CallVideoFrame, CallVideoFrame.Pixels) -> Void] = []
        var stops = 0
        var frames = 0
        let video = CallVideoWindow(window: window, subscribe: { update in
            updates.append(update)
            return { stops += 1 }
        }) { if $0 != nil { frames += 1 } }
        XCTAssertTrue(updates.isEmpty)
        windows.update(window) { $0.isVisible = true }
        let old = try XCTUnwrap(updates.first)
        video.isPaused = true
        video.isPaused = false
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(updates.count, 2)
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout))
        old(frame, pixels)
        XCTAssertEqual(frames, 0)
        updates.last?(frame, pixels)
        XCTAssertEqual(frames, 1)
        windows.update(window) { $0.isMinimized = true }
        XCTAssertEqual(stops, 2)
        windows.update(window) { $0.isMinimized = false }
        XCTAssertEqual(updates.count, 3)
        windows.close(window)
        XCTAssertEqual(stops, 3)
    }

    func testStopDuringSynchronousFirstFrame() {
        let subscription = CallVideoSubscription()
        var stops = 0
        var values: [Int] = []
        let needsInitial = subscription.start({ send in
            send(1)
            send(2)
            return { stops += 1 }
        }, receive: { value in
            values.append(value)
            subscription.stop()
        })
        XCTAssertFalse(needsInitial)
        XCTAssertEqual(values, [1])
        subscription.stop()
        XCTAssertEqual(stops, 1)
    }

    func testCancellingOpeningIgnoresReentrantAndLateCompletion() throws {
        var done: (() -> Void)?
        var events: [String] = []
        let transition = try XCTUnwrap(CallWindowTransition.begin(animate: { done = $0 }, cancel: {
            events.append("release")
            done?()
        }, completion: { events.append("attach") }))
        transition.cancel()
        transition.cancel()
        done?()
        XCTAssertEqual(events, ["release"])
    }

    func testWindowOpeningCompletesOnlyOnce() throws {
        var done: (() -> Void)?
        var attached = 0
        let transition = try XCTUnwrap(CallWindowTransition.begin(animate: { done = $0 }, cancel: {
            XCTFail("Cancelled a completed transition")
        }, completion: { attached += 1 }))
        done?()
        done?()
        transition.cancel()
        XCTAssertEqual(attached, 1)
        XCTAssertNil(CallWindowTransition.begin(animate: { $0() }, cancel: {}, completion: { attached += 1 }))
        XCTAssertEqual(attached, 2)
    }

    func testDismissalHidesBeforeCompletionEvenWhenAnimationFinishesEarly() {
        for timing in ["inline", "hiding", "later"] {
            var events: [String] = []
            var finish: (() -> Void)?
            CallWindowTransition.dismiss(animate: { done in
                finish = done
                if timing == "inline" { done() }
            }, follow: { events.append("follow") }, hide: {
                if timing == "hiding" { finish?() }
                events.append("hide")
            }) { events.append("complete") }
            if timing == "later" { XCTAssertEqual(events, ["follow", "hide"]) }
            finish?()
            finish?()
            XCTAssertEqual(events, timing == "inline" ? ["hide", "complete"] : ["follow", "hide", "complete"])
        }
    }

    func testPauseDuringMetricsDefersFrameAcrossResizeAndRestore() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        let window = NSObject()
        windows.update(window) { $0.isVisible = true }
        var widths: [Int] = [], callbacks = 0
        let video = CallVideoWindow(window: window) { if let image = $0 { widths.append(image.width) } }
        video.firstFrameRendered = { callbacks += 1 }
        video.videoMetricsDidUpdate = { [weak video] _ in video?.isPaused = true }
        video.display(try XCTUnwrap(CallVideoFrame(pixelLayout: layout)), pixels: pixels)
        video.resize(to: try XCTUnwrap(CallVideoViewport(width: 2, height: 2, gravity: .aspectFit)))
        windows.update(window) { $0.isMinimized = true }
        windows.update(window) { $0.isMinimized = false }
        XCTAssertEqual(widths, [])
        XCTAssertEqual(callbacks, 0)
        video.isPaused = false
        XCTAssertEqual(widths, [2])
        XCTAssertEqual(callbacks, 1)
    }

    func testPresentationLifecycle() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        let windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        let window = NSObject()
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: layout))
        var shown: [PlatformImage?] = []
        let video = CallVideoWindow(window: window) { shown.append($0) }
        XCTAssertEqual(windows.observationCount(of: window), 1)
        var callbacks = 0
        video.firstFrameRendered = { callbacks += 1 }
        let visible = PlatformWindowState(isVisible: true, isOrderedIn: true)
        video.display(frame, pixels: pixels)
        windows.update(window) { $0 = visible }
        video.display(frame, pixels: .bgra([], stride: 0))
        XCTAssertEqual(callbacks, 0)
        video.display(frame, pixels: pixels)
        XCTAssertEqual(video.videoMetrics, frame.metrics)
        XCTAssertEqual(callbacks, 1)
        windows.update(window) { $0.isMinimized = true }
        video.display(frame, pixels: pixels)
        XCTAssertEqual(shown.count, 1)
        windows.update(window) { $0 = visible }
        windows.update(window) { $0.isKey = true }
        video.isPaused = true
        video.display(frame, pixels: pixels)
        let first = try XCTUnwrap(shown.first ?? nil)
        XCTAssertEqual(shown, [first, first])
        windows.close(window)
        XCTAssertEqual(windows.observationCount(of: window), 0)
        video.close()
        video.isPaused = false
        windows.update(window) { $0 = visible }
        video.display(frame, pixels: pixels)
        XCTAssertNil(video.videoMetrics)
        XCTAssertEqual(shown.count, 3)
        XCTAssertNil(shown.last ?? nil)
    }
}
