import ColorPalette
import ImageDecodeXPC
import Foundation
import LoomCore
import LoomUI
import PlatformServices; import Colors
import SwiftSignalKit
import XCTest
@testable import TelegramMedia

private final class WallpaperFixture {
    var subscriber: Subscriber<ImageRenderData, NoError>?
    var values: [ImageDataTransformation] = [], requests: [[(Data, ImageDecodeOptions)]] = [], pending: [([LoomPixelImage?]) -> Void] = []
    var delayed = false, disposals = 0
    weak var fullSize: LoomPixelImage?, thumbnail: LoomPixelImage?
    static let args = TransformImageArguments(corners: .init(), imageSize: NSSize(width: 16, height: 16), boundingSize: NSSize(width: 16, height: 16), emptyColor: .color(PlatformColor(red: 1, green: 0, blue: 0, alpha: 1).cgColor), scale: 1)

    var source: Signal<ImageRenderData, NoError> { Signal { s in self.subscriber = s; return ActionDisposable { self.disposals += 1 } } }
    func transformations(_ src: Signal<ImageRenderData, NoError>? = nil) -> Signal<ImageDataTransformation, NoError> {
        chatWallpaperInternal(src ?? source, prominent: false, scale: 1, drawPatternOnly: false, palette: dayClassicPalette, decodeImages: { [weak self] req, done in
            guard let self else { return }
            self.requests.append(req)
            if self.delayed { self.pending.append(done) } else { done(self.images()) }
        })
    }
    func start() -> Disposable { transformations().start(next: { self.values.append($0) }) }
    func emit() { subscriber?.putNext(ImageRenderData(Data([1]), Data([2]), true)) }
    func prepare(_ v: ImageDataTransformation, done: @escaping () -> Void = {}) { v.prepare?(Self.args, v.data, done) }
    func images() -> [LoomPixelImage?] {
        let f = makeSolidImage(red: 1), t = makeSolidImage(red: 0, green: 0, blue: 1)
        fullSize = f; thumbnail = t; return [f, t]
    }
}

final class WallpaperPreparedImagesTests: XCTestCase {
    private func assertImages(_ f: WallpaperFixture, alive: Bool) {
        if alive { XCTAssertNotNil(f.fullSize); XCTAssertNotNil(f.thumbnail) } else { XCTAssertNil(f.fullSize); XCTAssertNil(f.thumbnail) }
    }

    func testReplacementCancellationDiscardAndObsoleteHandling() {
        let r = WallpaperFixture(), d1 = r.start(); defer { d1.dispose() }
        r.emit(); autoreleasepool { r.prepare(r.values[0]) }; assertImages(r, alive: true)
        r.emit(); assertImages(r, alive: false); XCTAssertEqual(r.values.count, 2)
        XCTAssertNil(r.values[0].execute(WallpaperFixture.args, r.values[0].data))
        r.prepare(r.values[0]); XCTAssertEqual(r.requests.count, 1)

        let c = WallpaperFixture(), d2 = c.start()
        c.emit(); autoreleasepool { c.prepare(c.values[0]) }; assertImages(c, alive: true)
        d2.dispose(); assertImages(c, alive: false); XCTAssertEqual([c.disposals, c.values.count], [1, 1])

        let disc = WallpaperFixture(), d3 = disc.start(); defer { d3.dispose() }
        disc.emit(); autoreleasepool { disc.prepare(disc.values[0]) }
        disc.values.removeAll(); assertImages(disc, alive: false); XCTAssertEqual(disc.disposals, 0)
    }

    func testLatePreparationCompletedSourceAndMultipleSubscribers() {
        for replace in [false, true] {
            let f = WallpaperFixture(); f.delayed = true; let d = f.start(); defer { d.dispose() }
            f.emit(); var n = 0; f.prepare(f.values[0]) { n += 1 }
            if replace { f.emit() } else { d.dispose() }
            autoreleasepool { f.pending.removeFirst()(f.images()) }
            XCTAssertEqual(n, 1); assertImages(f, alive: false)
            f.prepare(f.values[0]) { n += 1 }; XCTAssertEqual([n, f.requests.count], [2, 1])
        }
        for delayed in [false, true] {
            let f = WallpaperFixture(); f.delayed = delayed; let d = f.start(); f.emit(); var n = 0
            if delayed {
                f.prepare(f.values[0]) { n += 1 }; f.subscriber?.putCompletion(); d.dispose()
                autoreleasepool { f.pending.removeFirst()(f.images()) }
                for _ in 0 ..< 1000 { f.prepare(f.values[0]) { n += 1 } }
                XCTAssertEqual(n, 1001)
            } else {
                autoreleasepool { f.prepare(f.values[0]) }; f.subscriber?.putCompletion(); d.dispose()
                f.prepare(f.values[0]) { n += 1 }; XCTAssertEqual(n, 1)
                XCTAssertNotNil(f.values[0].execute(WallpaperFixture.args, f.values[0].data))
            }
            XCTAssertEqual(f.requests.count, 1); assertImages(f, alive: true)
            f.values.removeAll(); assertImages(f, alive: false)
        }
        let sh = WallpaperFixture(), sig = sh.transformations(.single(ImageRenderData(Data([1]), Data([2]), true)) |> then(.never()))
        var first: ImageDataTransformation?, second: ImageDataTransformation?
        let d1 = sig.start(next: { first = $0 }), d2 = sig.start(next: { second = $0 }); defer { d2.dispose() }
        autoreleasepool { sh.prepare(first!) }; weak var ff = sh.fullSize, ft = sh.thumbnail
        autoreleasepool { sh.prepare(second!) }; d1.dispose()
        XCTAssertNil(ff); XCTAssertNil(ft); assertImages(sh, alive: true)
        sh.prepare(second!); XCTAssertEqual(sh.requests.count, 2)
    }

    func testTakeThenDeliverOnAndPartialFailureRetry() {
        let af = WallpaperFixture(), q = DispatchQueue(label: "WallpaperDisposalTests"); q.suspend()
        let asyncDone = expectation(description: "async")
        let d1 = (af.transformations() |> filter { $0.data.fullSizeComplete } |> take(1) |> deliverOn(Queue(queue: q))).start(next: { v in
            XCTAssertEqual(af.disposals, 1); XCTAssertNotNil(v.execute(WallpaperFixture.args, v.data)?.makeImage()); asyncDone.fulfill()
        })
        af.subscriber?.putNext(ImageRenderData(nil, nil, false)); af.subscriber?.putNext(ImageRenderData(nil, Data(), true))
        XCTAssertEqual(af.disposals, 1); q.resume(); wait(for: [asyncDone], timeout: 3); d1.dispose()

        let sf = WallpaperFixture(), syncDone = expectation(description: "sync")
        let d2 = (sf.transformations(.single(ImageRenderData(nil, Data(), true)) |> then(.never())) |> take(1) |> deliverOn(Queue(name: "WallpaperDisposalTests.sync"))).start(next: { v in
            XCTAssertNotNil(v.execute(WallpaperFixture.args, v.data)?.makeImage()); syncDone.fulfill()
        })
        wait(for: [syncDone], timeout: 3); d2.dispose()

        let p = WallpaperFixture(); p.delayed = true; let d3 = p.start(); defer { d3.dispose() }
        p.emit(); p.prepare(p.values[0])
        p.pending.removeFirst()([makeSolidImage(red: 0, green: 1, blue: 0), nil])
        p.prepare(p.values[0])
        XCTAssertEqual(p.requests.map { $0.map(\.0) }, [[Data([2]), Data([1])], [Data([1])]])
        p.pending.removeFirst()([makeSolidImage(red: 0, green: 0, blue: 1)])
        var done = false; p.prepare(p.values[0]) { done = true }
        XCTAssertTrue(done); XCTAssertEqual(p.requests.count, 2)
        let args = TransformImageArguments(corners: .init(), imageSize: NSSize(width: 16, height: 16), boundingSize: NSSize(width: 16, height: 16), scale: 1)
        XCTAssertEqual(p.values[0].execute(args, p.values[0].data)?.colorAt(CGPoint(x: 8, y: 8)).components?[1], 1)
    }
}
