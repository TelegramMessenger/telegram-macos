import Cocoa
import XCTest
import SwiftSignalKit
import ImageDecodeXPC
import TGUIKit
import ColorPalette
@testable import WallpaperMedia
@testable import TelegramMediaUtils

private final class WallpaperPreparationFixture {
    var subscriber: Subscriber<ImageRenderData, NoError>?
    var values: [ImageDataTransformation] = []
    var requests: [[(Data, ImageDecodeOptions)]] = []
    var pending: [([CGImage?]) -> Void] = []
    var delayed = false
    var disposals = 0
    weak var fullSize: CGImage?
    weak var thumbnail: CGImage?

    var source: Signal<ImageRenderData, NoError> {
        Signal { subscriber in
            self.subscriber = subscriber
            return ActionDisposable { self.disposals += 1 }
        }
    }

    func transformations(_ source: Signal<ImageRenderData, NoError>? = nil) -> Signal<ImageDataTransformation, NoError> {
        chatWallpaperInternal(source ?? self.source, prominent: false, scale: 1, drawPatternOnly: false, palette: dayClassicPalette, decodeImages: { [weak self] requests, completion in
            guard let self else { return }
            self.requests.append(requests)
            if self.delayed {
                self.pending.append(completion)
            } else {
                completion(self.images())
            }
        })
    }

    func start() -> Disposable {
        transformations().start(next: { self.values.append($0) })
    }

    func emit() {
        subscriber?.putNext(ImageRenderData(Data([1]), Data([2]), true))
    }

    func images() -> [CGImage?] {
        let fullSize = Self.image(.red)
        let thumbnail = Self.image(.blue)
        self.fullSize = fullSize
        self.thumbnail = thumbnail
        return [fullSize, thumbnail]
    }

    static func image(_ color: NSColor) -> CGImage {
        let context = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        return context.makeImage()!
    }

    static var arguments: TransformImageArguments {
        TransformImageArguments(corners: .init(), imageSize: NSSize(width: 16, height: 16), boundingSize: NSSize(width: 16, height: 16), intrinsicInsets: .init(), emptyColor: .color(.red), scale: 1)
    }

    func prepare(_ value: ImageDataTransformation, completion: @escaping () -> Void = {}) {
        value.prepare?(Self.arguments, value.data, completion)
    }
}

final class WallpaperPreparedImagesTests: XCTestCase {
    func testReplacementReleasesPreparedFullSizeAndThumbnail() {
        let fixture = WallpaperPreparationFixture()
        let disposable = fixture.start()
        defer { disposable.dispose() }
        fixture.emit()
        autoreleasepool { fixture.prepare(fixture.values[0]) }
        XCTAssertNotNil(fixture.fullSize)
        XCTAssertNotNil(fixture.thumbnail)
        fixture.emit()
        XCTAssertNil(fixture.fullSize)
        XCTAssertNil(fixture.thumbnail)
        XCTAssertEqual(fixture.values.count, 2)
    }

    func testCancellationReleasesPreparedFullSizeAndThumbnail() {
        let fixture = WallpaperPreparationFixture()
        let disposable = fixture.start()
        fixture.emit()
        autoreleasepool { fixture.prepare(fixture.values[0]) }
        XCTAssertNotNil(fixture.fullSize)
        XCTAssertNotNil(fixture.thumbnail)
        disposable.dispose()
        XCTAssertNil(fixture.fullSize)
        XCTAssertNil(fixture.thumbnail)
        XCTAssertEqual(fixture.disposals, 1)
        XCTAssertEqual(fixture.values.count, 1)
    }

    func testLatePreparationCannotRestoreReplacedOrCancelledImages() {
        for replacement in [false, true] {
            let fixture = WallpaperPreparationFixture()
            fixture.delayed = true
            let disposable = fixture.start()
            defer { disposable.dispose() }
            fixture.emit()
            var completed = 0
            fixture.prepare(fixture.values[0]) { completed += 1 }
            if replacement { fixture.emit() } else { disposable.dispose() }
            autoreleasepool { fixture.pending.removeFirst()(fixture.images()) }
            XCTAssertEqual(completed, 1)
            XCTAssertNil(fixture.fullSize)
            XCTAssertNil(fixture.thumbnail)
            fixture.prepare(fixture.values[0]) { completed += 1 }
            XCTAssertEqual(completed, 2)
            XCTAssertEqual(fixture.requests.count, 1)
        }
    }

    func testCompletedSourceRetainsCurrentImagesAndPreparesInline() {
        let fixture = WallpaperPreparationFixture()
        let disposable = fixture.start()
        fixture.emit()
        autoreleasepool { fixture.prepare(fixture.values[0]) }
        fixture.subscriber?.putCompletion()
        disposable.dispose()
        var completed = 0
        fixture.prepare(fixture.values[0]) { completed += 1 }
        XCTAssertEqual(completed, 1)
        XCTAssertEqual(fixture.requests.count, 1)
        XCTAssertNotNil(fixture.fullSize)
        XCTAssertNotNil(fixture.thumbnail)
        XCTAssertNotNil(fixture.values[0].execute(WallpaperPreparationFixture.arguments, fixture.values[0].data))
        fixture.values.removeAll()
        XCTAssertNil(fixture.fullSize)
        XCTAssertNil(fixture.thumbnail)
    }

    func testDiscardedTransformationReleasesImagesWhileSubscriptionIsActive() {
        let fixture = WallpaperPreparationFixture()
        let disposable = fixture.start()
        defer { disposable.dispose() }
        fixture.emit()
        autoreleasepool { fixture.prepare(fixture.values[0]) }
        fixture.values.removeAll()
        XCTAssertNil(fixture.fullSize)
        XCTAssertNil(fixture.thumbnail)
        XCTAssertEqual(fixture.disposals, 0)
    }

    func testCancellingOneSubscriberPreservesOtherPreparedImages() {
        let fixture = WallpaperPreparationFixture()
        let signal = fixture.transformations(.single(ImageRenderData(Data([1]), Data([2]), true)) |> then(.never()))
        var first: ImageDataTransformation?
        var second: ImageDataTransformation?
        let firstDisposable = signal.start(next: { first = $0 })
        let secondDisposable = signal.start(next: { second = $0 })
        defer { secondDisposable.dispose() }
        autoreleasepool { fixture.prepare(first!) }
        weak var firstFullSize = fixture.fullSize
        weak var firstThumbnail = fixture.thumbnail
        autoreleasepool {
            fixture.prepare(second!)
        }
        firstDisposable.dispose()
        XCTAssertNil(firstFullSize)
        XCTAssertNil(firstThumbnail)
        XCTAssertNotNil(fixture.fullSize)
        XCTAssertNotNil(fixture.thumbnail)
        fixture.prepare(second!)
        XCTAssertEqual(fixture.requests.count, 2)
    }

    func testObsoleteTransformationDoesNotDraw() {
        let fixture = WallpaperPreparationFixture()
        let disposable = fixture.start()
        defer { disposable.dispose() }
        fixture.emit()
        autoreleasepool { fixture.prepare(fixture.values[0]) }
        fixture.emit()
        XCTAssertNil(fixture.values[0].execute(WallpaperPreparationFixture.arguments, fixture.values[0].data))
        fixture.prepare(fixture.values[0])
        XCTAssertEqual(fixture.requests.count, 1)
    }
}

final class WallpaperDisposalTests: XCTestCase {
    func testAsynchronousTakeThenDeliverOnCanRenderAfterUpstreamDisposal() {
        let fixture = WallpaperPreparationFixture()
        let queue = DispatchQueue(label: "WallpaperDisposalTests")
        queue.suspend()
        let rendered = expectation(description: "Emitted pattern still renders")
        let signal = fixture.transformations()
        |> filter { $0.data.fullSizeComplete }
        |> take(1)
        |> deliverOn(Queue(queue: queue))
        let disposable = signal.start(next: { value in
            XCTAssertEqual(fixture.disposals, 1)
            let context = value.execute(WallpaperPreparationFixture.arguments, value.data)
            XCTAssertNotNil(context)
            XCTAssertNotNil(context?.generateImage())
            rendered.fulfill()
        })
        fixture.subscriber?.putNext(ImageRenderData(nil, nil, false))
        fixture.subscriber?.putNext(ImageRenderData(nil, Data(), true))
        XCTAssertEqual(fixture.disposals, 1)
        queue.resume()
        wait(for: [rendered], timeout: 3)
        disposable.dispose()
    }

    func testSynchronousTakeThenDeliverOnCanRenderAfterUpstreamDisposal() {
        let fixture = WallpaperPreparationFixture()
        let rendered = expectation(description: "Synchronous source survives take")
        let source: Signal<ImageRenderData, NoError> = .single(ImageRenderData(nil, Data(), true)) |> then(.never())
        let disposable = (fixture.transformations(source) |> take(1) |> deliverOn(Queue(name: "WallpaperDisposalTests.synchronous"))).start(next: { value in
            XCTAssertNotNil(value.execute(WallpaperPreparationFixture.arguments, value.data)?.generateImage())
            rendered.fulfill()
        })
        wait(for: [rendered], timeout: 3)
        disposable.dispose()
    }
}

final class WallpaperPreparationBehaviorTests: XCTestCase {
    func testNaturalCompletionBeforeDecodeRetainsLateCurrentImages() {
        let fixture = WallpaperPreparationFixture()
        fixture.delayed = true
        let disposable = fixture.start()
        fixture.emit()
        var completed = 0
        fixture.prepare(fixture.values[0]) { completed += 1 }
        fixture.subscriber?.putCompletion()
        disposable.dispose()
        autoreleasepool { fixture.pending.removeFirst()(fixture.images()) }
        XCTAssertEqual(completed, 1)
        XCTAssertNotNil(fixture.fullSize)
        XCTAssertNotNil(fixture.thumbnail)
        for _ in 0 ..< 1000 {
            fixture.prepare(fixture.values[0]) { completed += 1 }
        }
        XCTAssertEqual(completed, 1001)
        XCTAssertEqual(fixture.requests.count, 1)
        fixture.values.removeAll()
        XCTAssertNil(fixture.fullSize)
        XCTAssertNil(fixture.thumbnail)
    }

    func testPartialFailureRetriesOnlyMissingPixelsAndPreservesSuccessfulImage() {
        let fixture = WallpaperPreparationFixture()
        fixture.delayed = true
        let disposable = fixture.start()
        defer { disposable.dispose() }
        fixture.emit()
        fixture.prepare(fixture.values[0])
        let fullSize = WallpaperPreparationFixture.image(.green)
        fixture.pending.removeFirst()([fullSize, nil])
        fixture.prepare(fixture.values[0])
        XCTAssertEqual(fixture.requests.map { $0.map { $0.0 } }, [[Data([2]), Data([1])], [Data([1])]])
        fixture.pending.removeFirst()([WallpaperPreparationFixture.image(.blue)])
        var completed = false
        fixture.prepare(fixture.values[0]) { completed = true }
        XCTAssertTrue(completed)
        XCTAssertEqual(fixture.requests.count, 2)
        let arguments = TransformImageArguments(corners: .init(), imageSize: NSSize(width: 16, height: 16), boundingSize: NSSize(width: 16, height: 16), intrinsicInsets: .init(), scale: 1)
        let context = fixture.values[0].execute(arguments, fixture.values[0].data)
        XCTAssertNotNil(context)
        XCTAssertEqual(context?.colorAt(CGPoint(x: 8, y: 8)).greenComponent, 1)
    }
}
