import Cocoa
import XCTest
import SwiftSignalKit
@testable import TGUIKit
@testable import LoomNative

final class TransformImageDataReleaseTests: XCTestCase {
    override func setUp() { TGUIKitTestBootstrap.install() }

    private func arguments(_ side: CGFloat = 20) -> TransformImageArguments {
        TransformImageArguments(corners: .init(), imageSize: NSSize(width: side, height: side), boundingSize: NSSize(width: side, height: side), intrinsicInsets: .init(), resizeMode: .none, scale: 1)
    }

    private func draw(_ value: TransformImageArguments) -> DrawingContext {
        let context = DrawingContext(size: value.drawingSize, scale: 1, clear: true)
        context.withContext { ctx in
            ctx.setFillColor(NSColor.red.cgColor)
            ctx.fill(CGRect(origin: .zero, size: value.drawingSize))
        }
        return context
    }

    private final class Source {
        var subscriptions = 0
        var executions: [TransformImageArguments] = []
        var prepares = 0
        weak var lastData: ImageRenderData?
        var completes = true
        var fullSizeComplete = true
        var reloadable = true
        var usesPrepare = false

        func signal(_ draw: @escaping (TransformImageArguments) -> DrawingContext?) -> Signal<ImageDataTransformation, NoError> {
            return Signal { [weak self] subscriber in
                guard let self else { return EmptyDisposable }
                self.subscriptions += 1
                let data = ImageRenderData(nil, Data(repeating: 7, count: 64 * 1024), self.fullSizeComplete)
                self.lastData = data
                let prepare: ((TransformImageArguments, ImageRenderData, @escaping () -> Void) -> Void)? = self.usesPrepare ? { [weak self] _, _, completion in
                    self?.prepares += 1
                    completion()
                } : nil
                subscriber.putNext(ImageDataTransformation(data: data, reloadable: self.reloadable, prepare: prepare, execute: { [weak self] value, _ in
                    DispatchQueue.main.async { self?.executions.append(value) }
                    return draw(value)
                }))
                if self.completes {
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
    }

    private func spin(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func bind(_ view: TransformImageView, _ source: Source, value: TransformImageArguments, alreadyRendered: TransformImageArguments? = nil, cacheImage: @escaping (TransformImageResult) -> Void = { _ in }) {
        view.set(arguments: value)
        autoreleasepool {
            view.setSignal(source.signal { [unowned self] in self.draw($0) }, synchronousLoad: true, cacheImage: cacheImage, alreadyRendered: alreadyRendered)
        }
        spin()
    }

    func testFinalRenderOfCompletedSourceReleasesData() {
        let view = TransformImageView(), source = Source()
        bind(view, source, value: arguments())
        XCTAssertNotNil(view.image)
        XCTAssertNil(source.lastData)
        XCTAssertEqual(source.subscriptions, 1)
    }

    func testSourcesThatCannotReloadKeepData() {
        for setup in [{ (s: Source) in s.reloadable = false }, { s in s.completes = false }, { s in s.fullSizeComplete = false }] {
            let view = TransformImageView(), source = Source()
            setup(source)
            bind(view, source, value: arguments())
            XCTAssertNotNil(source.lastData)
            view.dispose()
            spin()
            XCTAssertNil(source.lastData)
        }
    }

    func testResizeAfterReleaseReloadsAndRendersNewSize() {
        let view = TransformImageView(), source = Source()
        let rendered = expectation(description: "reloaded render")
        var widths: [Int] = []
        bind(view, source, value: arguments(), cacheImage: { result in
            widths.append(result.image?.width ?? 0)
            if widths.count == 2 { rendered.fulfill() }
        })
        XCTAssertNil(source.lastData)
        XCTAssertEqual(widths, [20])
        view.set(arguments: arguments(40))
        wait(for: [rendered], timeout: 5)
        XCTAssertEqual(widths, [20, 40])
        XCTAssertEqual(view.image?.width, 40)
        XCTAssertEqual(source.subscriptions, 2)
        spin()
        XCTAssertNil(source.lastData)
    }

    func testRepeatedArgumentsAfterReleaseDoNotReload() {
        let view = TransformImageView(), source = Source(), value = arguments()
        bind(view, source, value: value)
        for _ in 0 ..< 10 { view.set(arguments: value) }
        spin()
        XCTAssertEqual(source.subscriptions, 1)
        XCTAssertEqual(source.executions, [value])
    }

    func testClearAndNewSignalsDropTheReleasedSource() {
        for reset in [{ (v: TransformImageView) in v.clear() }, { v in v.dispose() }, { v in v.setSignal(signal: .single(nil)) }] {
            let view = TransformImageView(), source = Source()
            bind(view, source, value: arguments())
            reset(view)
            view.set(arguments: arguments(40))
            spin(0.2)
            XCTAssertEqual(source.subscriptions, 1)
        }
    }

    func testAlreadyRenderedSkipsPrepareAndReleasesData() {
        let value = arguments()
        let skipped = Source(), view = TransformImageView()
        skipped.usesPrepare = true
        bind(view, skipped, value: value, alreadyRendered: value)
        XCTAssertEqual(skipped.prepares, 0)
        XCTAssertEqual(skipped.executions, [])
        XCTAssertNil(skipped.lastData)

        let control = Source(), controlView = TransformImageView()
        control.usesPrepare = true
        bind(controlView, control, value: value)
        XCTAssertEqual(control.prepares, 1)
        XCTAssertEqual(control.executions, [value])
    }

    func testIncompleteDataStillPreparesWhenArgumentsMatch() {
        let value = arguments(), source = Source(), view = TransformImageView()
        source.usesPrepare = true
        source.fullSizeComplete = false
        bind(view, source, value: value, alreadyRendered: value)
        XCTAssertEqual(source.prepares, 1)
        XCTAssertEqual(source.executions, [value])
    }

    func testLayerHostReleasesAndReloads() {
        let layer = TransformImageLayer(), source = Source()
        layer.set(arguments: arguments())
        autoreleasepool {
            layer.setSignal(source.signal { [unowned self] in self.draw($0) }, synchronousLoad: true)
        }
        spin()
        XCTAssertNil(source.lastData)
        let rendered = expectation(description: "layer reload")
        layer.imageUpdated = { [weak layer] _ in
            if layer?.image?.width == 30 { rendered.fulfill() }
        }
        layer.set(arguments: arguments(30))
        wait(for: [rendered], timeout: 5)
        XCTAssertEqual(source.subscriptions, 2)
    }
    private func tagged(_ tag: Int, executed: @escaping (Int) -> Void = { _ in }) -> ImageDataTransformation {
        return ImageDataTransformation(data: ImageRenderData(nil, Data(repeating: UInt8(tag), count: 16), true), reloadable: true, execute: { value, _ in
            executed(tag)
            usleep(20_000)
            let context = DrawingContext(size: value.drawingSize, scale: 1, clear: true)
            context.withContext { ctx in
                ctx.setFillColor(NSColor(white: CGFloat(tag) / 10, alpha: 1).cgColor)
                ctx.fill(CGRect(origin: .zero, size: value.drawingSize))
            }
            return context
        })
    }

    func testSecondCompleteEmissionAfterFirstRenderIsShown() {
        var subscriber: Subscriber<ImageDataTransformation, NoError>?
        let signal = Signal<ImageDataTransformation, NoError> { s in
            subscriber = s
            return EmptyDisposable
        }
        let view = TransformImageView()
        var delivered = 0
        view.set(arguments: arguments())
        view.setSignal(signal, cacheImage: { _ in delivered += 1 })
        subscriber?.putNext(tagged(1))
        spin(0.3)
        let first = view.image
        XCTAssertNotNil(first)
        subscriber?.putNext(tagged(2))
        subscriber?.putCompletion()
        spin(0.5)
        XCTAssertEqual(delivered, 2)
        XCTAssertFalse(view.image === first)
        view.dispose()
    }

    func testBackAndForthArgumentsAfterReleaseEndOnLatest() {
        let signal = Signal<ImageDataTransformation, NoError> { [unowned self] s in
            s.putNext(self.tagged(3))
            s.putCompletion()
            return EmptyDisposable
        }
        let view = TransformImageView()
        view.set(arguments: arguments(20))
        view.setSignal(signal)
        spin(0.3)
        XCTAssertEqual(view.image?.width, 20)
        view.set(arguments: arguments(40))
        view.set(arguments: arguments(20))
        view.set(arguments: arguments(30))
        spin(0.6)
        XCTAssertEqual(view.image?.width, 30)
        view.set(arguments: arguments(50))
        view.set(arguments: arguments(30))
        spin(0.6)
        XCTAssertEqual(view.image?.width, 30)
    }

    func testDisposeDuringReloadDropsReload() {
        let gate = DispatchSemaphore(value: 0)
        var subscriptions = 0
        let signal = Signal<ImageDataTransformation, NoError> { [unowned self] s in
            subscriptions += 1
            if subscriptions > 1 { gate.wait() }
            s.putNext(self.tagged(4))
            s.putCompletion()
            return EmptyDisposable
        }
        let view = TransformImageView()
        view.set(arguments: arguments(20))
        view.setSignal(signal)
        spin(0.3)
        view.set(arguments: arguments(40))
        spin(0.05)
        view.dispose()
        gate.signal()
        spin(0.5)
        XCTAssertEqual(view.image?.width, 20)
    }

    func testNewSignalDuringReloadNeverShowsOldPhoto() {
        let gate = DispatchSemaphore(value: 0)
        var oldSubscriptions = 0
        let old = Signal<ImageDataTransformation, NoError> { [unowned self] s in
            oldSubscriptions += 1
            if oldSubscriptions > 1 { gate.wait() }
            s.putNext(self.tagged(5))
            s.putCompletion()
            return EmptyDisposable
        }
        var executed: [Int] = []
        let new = Signal<ImageDataTransformation, NoError> { [unowned self] s in
            s.putNext(self.tagged(6, executed: { tag in DispatchQueue.main.async { executed.append(tag) } }))
            s.putCompletion()
            return EmptyDisposable
        }
        let view = TransformImageView()
        view.set(arguments: arguments(20))
        view.setSignal(old)
        spin(0.3)
        view.set(arguments: arguments(40))
        spin(0.05)
        view.setSignal(new)
        gate.signal()
        spin(0.5)
        XCTAssertEqual(executed, [6])
        XCTAssertEqual(view.image?.width, 40)
    }

    func testReloadKeepsTheBindersCrossfade() {
        for animate in [true, false] {
            let view = TransformImageView(), source = Source()
            let rendered = expectation(description: "reload \(animate)")
            var animated: Bool?
            view.set(arguments: arguments())
            view.setSignal(source.signal { [unowned self] in self.draw($0) }, animate: animate, synchronousLoad: true, cacheImage: { [weak view] result in
                if result.image?.width == 40 {
                    animated = view?.layer?.animation(forKey: "contents") != nil
                    rendered.fulfill()
                }
            })
            spin()
            XCTAssertNil(source.lastData)
            view.set(arguments: arguments(40))
            wait(for: [rendered], timeout: 5)
            XCTAssertEqual(source.subscriptions, 2)
            XCTAssertEqual(animated, animate)
        }
    }

    func testResizeLatencyWithReleasedData() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("transform-release-\(UUID().uuidString).bin")
        try Data(repeating: 3, count: 600 * 1024).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        func measure(reloadable: Bool) -> (median: Double, main: Double, subscriptions: Int) {
            var subscriptions = 0
            let signal = Signal<ImageDataTransformation, NoError> { subscriber in
                subscriptions += 1
                let bytes = try? Data(contentsOf: url)
                subscriber.putNext(ImageDataTransformation(data: ImageRenderData(nil, bytes, true), reloadable: reloadable, execute: { [unowned self] value, _ in self.draw(value) }))
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let view = TransformImageView()
            var pending: XCTestExpectation?
            var target = 0
            view.set(arguments: arguments(100))
            view.setSignal(signal, synchronousLoad: false, cacheImage: { result in
                if result.image?.width == target { pending?.fulfill() }
            })
            var samples: [Double] = [], mainSamples: [Double] = []
            for step in 0 ..< 41 {
                spin(0.01)
                let side = CGFloat(step % 2 == 0 ? 120 : 100) + CGFloat(step)
                target = Int(side)
                let done = expectation(description: "render \(step)")
                pending = done
                let started = CACurrentMediaTime()
                view.set(arguments: arguments(side))
                mainSamples.append((CACurrentMediaTime() - started) * 1000)
                wait(for: [done], timeout: 5)
                samples.append((CACurrentMediaTime() - started) * 1000)
            }
            view.dispose()
            samples.sort()
            mainSamples.sort()
            return (samples[samples.count / 2], mainSamples[mainSamples.count / 2], subscriptions)
        }
        _ = measure(reloadable: false)
        let kept = measure(reloadable: false), released = measure(reloadable: true)
        print("resize render latency median: kept \(String(format: "%.3f", kept.median)) ms (main \(String(format: "%.3f", kept.main)) ms, \(kept.subscriptions) source starts), released \(String(format: "%.3f", released.median)) ms (main \(String(format: "%.3f", released.main)) ms, \(released.subscriptions) source starts)")
        XCTAssertEqual(kept.subscriptions, 1)
        XCTAssertEqual(released.subscriptions, 42)
    }
}
