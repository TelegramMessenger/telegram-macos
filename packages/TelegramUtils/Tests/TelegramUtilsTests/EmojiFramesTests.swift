import Colors
import Foundation
import FoundationUtils
import LoomApp
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramTheme
@testable import TelegramUtils
import XCTest

final class EmojiFramesTests: XCTestCase {
    private final class StubSource: FrameSourceProviding {
        var descriptors: [FrameSourceDescriptor] = [], uniqueCount = 0, active = 0, cancelled = 0
        var openedKeys: [String] = [], closedKeys: [String] = [], sinks: [FrameSourceSink] = []
        var frameCalls: [(request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32, cache: Bool)] = []
        var syncPixels: FrameSourcePixels?
        var thumbnail: FrameSourceOutline?
        func register(_ source: FrameSourceResolved) -> FrameSourceRegistration? {
            thumbnail = source.outline
            return register(source.descriptor, load: source.load)
        }
        private var keys: [FrameSourceDescriptor: String] = [:]

        func register(_ descriptor: FrameSourceDescriptor, load: @escaping FrameSourceLoader) -> FrameSourceRegistration? {
            descriptors.append(descriptor)
            if keys[descriptor] == nil {
                uniqueCount += 1
                keys[descriptor] = "k\(uniqueCount)"
            }
            active += 1
            return FrameSourceRegistration(key: keys[descriptor]!) { [weak self] in
                self?.active -= 1
                self?.cancelled += 1
            }
        }
        func resolve(_: String, _: @escaping (String) -> FrameSourceResolved?) {}
        func open(_ key: String) { openedKeys.append(key) }
        func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32) {
            frames(request, key: key, first: first, count: count, step: step, width: width, height: height, cache: false)
        }
        func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32, cache: Bool) {
            frameCalls.append((request, key, first, count, step, width, height, cache))
            if let syncPixels { sinks.forEach { $0.frames(request, pixels: syncPixels) } }
        }
        func close(_ key: String) { closedKeys.append(key) }
        func attach(_ sink: FrameSourceSink?) { if let sink { sinks.append(sink) } else { sinks.removeAll() } }
        func detach(_ sink: FrameSourceSink) { sinks.removeAll { $0 === sink } }
    }

    private func makeFile(id: Int64, mime: String = "application/x-tgsticker", name: String = "e.tgs",
                          dimensions: PixelDimensions? = nil, singleColor: Bool = false,
                          pack: StickerPackReference? = nil, thumbnail: Data? = nil) -> TelegramMediaFile {
        var attributes: [TelegramMediaFileAttribute] = [
            .FileName(fileName: name),
            .CustomEmoji(isPremium: false, isSingleColor: singleColor, alt: "😀", packReference: pack),
        ]
        if let dimensions { attributes.append(.ImageSize(size: dimensions)) }
        let resource = CloudDocumentMediaResource(datacenterId: 1, fileId: id, accessHash: 1, size: 1, fileReference: nil, fileName: name)
        return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
                                 resource: resource, previewRepresentations: [], videoThumbnails: [],
                                 immediateThumbnailData: thumbnail, mimeType: mime, size: 1, attributes: attributes,
                                 alternativeRepresentations: [])
    }

    func testOutlineUsesRegisteredFileWithoutLoadingFrames() throws {
        let source = StubSource(), thumbnail = Data([1, 2, 3])
        let file = makeFile(id: 900, dimensions: PixelDimensions(width: 512, height: 256), thumbnail: thumbnail)
        let registration = try XCTUnwrap(EmojiFrames.register(file: file, engine: nil, source: source))
        defer { registration.cancel() }
        var received: (Data?, CGSize)?
        let outline = try XCTUnwrap(source.thumbnail)
        _ = outline { received = ($0, $1) }
        XCTAssertEqual(received?.0, thumbnail)
        XCTAssertEqual(received?.1, CGSize(width: 512, height: 256))
        XCTAssertTrue(source.openedKeys.isEmpty)
    }

    func testSameFileFromTwoPlacesSharesKeyAndDescriptor() throws {
        let source = StubSource()
        let file = makeFile(id: 901, singleColor: true)
        let first = try XCTUnwrap(EmojiFrames.register(file: file, engine: nil, textColor: .black, source: source))
        let second = try XCTUnwrap(EmojiFrames.register(fileId: 901, file: file, engine: nil, textColor: .white, source: source))
        XCTAssertEqual(first.key, second.key)
        XCTAssertEqual(source.uniqueCount, 1)
        XCTAssertEqual(source.descriptors, Array(repeating: FrameSourceDescriptor(kind: .lottie, contentId: "emoji/901", tintable: true), count: 2))
        XCTAssertEqual(first.source(.loop), "frames:\(first.key):loop")
        XCTAssertEqual(second.source(.playCount(2)), "frames:\(second.key):once:count=2:end=first")
        let webp = makeFile(id: 904, mime: "image/webp", name: "e.webp")
        let webm = makeFile(id: 905, mime: "video/webm", name: "e.webm")
        let still = try XCTUnwrap(EmojiFrames.register(file: webp, engine: nil, source: source))
        let video = try XCTUnwrap(EmojiFrames.register(file: webm, engine: nil, source: source))
        let unknown = try XCTUnwrap(EmojiFrames.register(fileId: 906, engine: nil, source: source))
        XCTAssertEqual([still.kind, video.kind, unknown.kind], [.stillImage, .videoWebm, .auto])
        XCTAssertEqual(still.source(.loop), "frames:\(still.key):still")
        XCTAssertTrue(unknown.placeholder && !still.placeholder)
        [first, second, still, video, unknown].forEach { $0.cancel() }
        XCTAssertEqual(source.active, 0)
        XCTAssertEqual(source.cancelled, 5)
    }

    func testPremiumEffectHasItsOwnUntintedLottieSource() throws {
        let source = StubSource(), plain = makeFile(id: 907, mime: "video/webm", name: "e.webm", singleColor: true)
        XCTAssertNil(EmojiFrames.registerEffect(of: plain, engine: nil, source: source))
        let effect = TelegramMediaFile.VideoThumbnail(dimensions: PixelDimensions(width: 768, height: 768), resource: CloudDocumentSizeMediaResource(datacenterId: 1, documentId: 907, accessHash: 1, sizeSpec: "f", fileReference: nil))
        let premium = TelegramMediaFile(fileId: plain.fileId, partialReference: nil, resource: plain.resource, previewRepresentations: [], videoThumbnails: [effect],
                                        immediateThumbnailData: nil, mimeType: plain.mimeType, size: 1, attributes: plain.attributes, alternativeRepresentations: [])
        let sticker = try XCTUnwrap(EmojiFrames.register(file: premium, engine: nil, source: source))
        let animation = try XCTUnwrap(EmojiFrames.registerEffect(of: premium, engine: nil, source: source))
        XCTAssertNotEqual(sticker.key, animation.key)
        XCTAssertEqual(source.descriptors.last, FrameSourceDescriptor(kind: .lottie, contentId: "sticker-effect/907"))
        animation.cancel()
        XCTAssertEqual(source.active, 1)
    }

    func testPlayModeTable() {
        let table: [(EmojiFramePlayback, Bool, String)] = [
            (.loop, false, "loop"), (.loop, true, "still"), (.loopRange(2 ... 10), false, "loop:from=2:to=10"),
            (.once, false, "once:end=first"), (.onceEnd, false, "once:end=last"), (.toEnd(from: 5), false, "once:from=5:end=last"),
            (.toStart(from: 5), false, "once:end=first"), (.framesCount(1), false, "still"), (.framesCount(4), false, "once:to=3:end=last"),
            (.onceToFrame(7), false, "once:to=7:end=last"), (.playCount(2), false, "once:count=2:end=first"),
            (.playCount(0), false, "still"), (.still, false, "still"),
        ]
        for (playback, still, expected) in table { XCTAssertEqual(playback.mode(still: still), expected) }
    }

    func testFitRectPreservesAspectRatio() {
        let wide = makeFile(id: 902, dimensions: PixelDimensions(width: 100, height: 60))
        let tall = makeFile(id: 903, dimensions: PixelDimensions(width: 60, height: 100))
        XCTAssertEqual(EmojiFrames.fitRect(for: wide, in: CGRect(x: 0, y: 0, width: 20, height: 20)), CGRect(x: 0, y: 4, width: 20, height: 12))
        XCTAssertEqual(EmojiFrames.fitRect(for: tall, in: CGRect(x: 10, y: 5, width: 20, height: 20)), CGRect(x: 14, y: 5, width: 12, height: 20))
        XCTAssertEqual(EmojiFrames.fitRect(for: nil, in: CGRect(x: 0, y: 0, width: 24, height: 20)), CGRect(x: 2, y: 0, width: 20, height: 20))
    }

    func testTintRulesMatchFileAttributes() {
        let plain = makeFile(id: 910)
        let paint = makeFile(id: 911, singleColor: true)
        let template = makeFile(id: 912, pack: .id(id: 1269403972611866647, accessHash: 0))
        let status = makeFile(id: 913, pack: .iconStatusEmoji)
        let blue = PlatformColor(0x0000ff)
        let red = PlatformColor(0xff0000)
        XCTAssertFalse(EmojiFrames.isTintable(plain))
        XCTAssertTrue(EmojiFrames.isTintable(paint) && EmojiFrames.isTintable(template) && EmojiFrames.isTintable(status))
        XCTAssertNil(EmojiFrames.tintColor(for: plain, textColor: .black))
        XCTAssertEqual(EmojiFrames.tintColor(for: paint, textColor: .black), .black)
        XCTAssertEqual(EmojiFrames.tintColor(for: template, textColor: .black), .black)
        XCTAssertEqual(EmojiFrames.tintColor(for: status, textColor: .black, defaultStatusColor: blue), blue)
        XCTAssertEqual(EmojiFrames.tintColor(for: plain, textColor: .black, explicit: red), red)
    }

    func testExtractFramesDeduplicatesHidesSpoilersAndKeepsUnknownEntries() throws {
        let source = StubSource()
        let file = makeFile(id: 920, dimensions: PixelDimensions(width: 100, height: 60), singleColor: true)
        let layout = try XCTUnwrap(LoomHostTextLayout(
            lines: [], origins: [], size: CGSize(width: 120, height: 24), lineHeight: 20,
            string: "a b c d", paletteIdentity: 1, supported: true,
            spoilers: [(NSRange(location: 4, length: 1), CGRect(x: 40, y: 0, width: 20, height: 20))],
            emojis: [
                (NSRange(location: 0, length: 1), "e1", CGRect(x: 0, y: 0, width: 20, height: 20)),
                (NSRange(location: 2, length: 1), "e1", CGRect(x: 20, y: 0, width: 20, height: 20)),
                (NSRange(location: 4, length: 1), "e1", CGRect(x: 40, y: 0, width: 20, height: 20)),
                (NSRange(location: 6, length: 1), "avatar", CGRect(x: 60, y: 0, width: 20, height: 20)),
            ]
        ))
        var regs: [FrameSourceRegistration] = []
        var seen: [FrameSourceDescriptor: FrameSourceRegistration] = [:]
        let result = EmojiFrames.extractFrames(from: layout, engine: nil, registrations: &regs, seen: &seen,
                                               still: false, source: source) { id in
            id == "e1" ? EmojiFrameEntry(file: file, textColor: .black, mode: EmojiFramePlayback.playCount(2).mode()) : nil
        }
        XCTAssertEqual(result.layout.emojis.map(\.id), ["avatar"])
        XCTAssertEqual(result.emojis.count, 2)
        XCTAssertEqual(source.uniqueCount, 1)
        XCTAssertEqual(regs.count, 1)
        guard case let .record(first) = result.emojis[0] else { return XCTFail("Expected frame record") }
        XCTAssertEqual(first["k"], .string("k1"))
        XCTAssertEqual(first["m"], .string("once:count=2:end=first"))
        XCTAssertEqual(first["y"], .double(4))
        XCTAssertEqual(first["h"], .double(12))
        regs.forEach { $0.cancel() }
        XCTAssertEqual(source.active, 0)
    }

    func testLoadResolvedDelayedBytesMissingEmptyAndCancel() {
        func drain() {
            let e = expectation(description: "drain")
            resourcesQueue.async { e.fulfill() }
            wait(for: [e], timeout: 2.0)
        }
        func awaitFirst(_ resolve: @escaping () -> Signal<TelegramMediaFile?, NoError>,
                        fetch: @escaping (TelegramMediaFile, DisposableSet) -> Signal<Data, NoError> = { _, _ in .complete() }) -> [FrameSourceLoaded?] {
            let done = expectation(description: "done")
            let out = Atomic<[FrameSourceLoaded?]>(value: [])
            let cancel = EmojiFrames.loadResolved(resolve: resolve, fetch: fetch, decode: { FrameSourceLoaded(data: $1, tintable: EmojiFrames.isTintable($0)) }) { item in
                if out.modify({ $0 + [item] }).count == 1 { done.fulfill() }
            }
            wait(for: [done], timeout: 2.0)
            drain()
            cancel()
            return out.with { $0 }
        }
        let file = makeFile(id: 930, singleColor: true, thumbnail: Data([4, 5, 6]))
        let pending = Promise<(Data?, CGSize)>(), outline = expectation(description: "outline")
        let subscription = (pending.get() |> take(1)).start(next: {
            XCTAssertEqual($0.0, file.immediateThumbnailData)
            outline.fulfill()
        })
        defer { subscription.dispose() }
        let bytes = Data([0x1f, 0x8b, 0x08, 0x00])
        let started = expectation(description: "started")
        let delivered = expectation(description: "delivered")
        let emit = Atomic<(() -> Void)?>(value: nil)
        let delayed = Atomic<[FrameSourceLoaded?]>(value: [])
        let cancelDelayed = EmojiFrames.loadResolved(
            pending: pending,
            resolve: { .single(file) },
            fetch: { _, _ in Signal { sub in
                _ = emit.swap { sub.putNext(bytes) }
                started.fulfill()
                return EmptyDisposable
            } },
            decode: {
                XCTAssertFalse(resourcesQueue.isCurrent())
                return FrameSourceLoaded(data: $1, tintable: EmojiFrames.isTintable($0))
            },
            deliver: { item in if delayed.modify({ $0 + [item] }).count == 1 { delivered.fulfill() } }
        )
        wait(for: [outline, started], timeout: 2.0)
        drain()
        emit.with({ $0 })?()
        wait(for: [delivered], timeout: 2.0)
        drain()
        let res = delayed.with { $0 }
        XCTAssertTrue(res.count == 1 && res[0]?.data == bytes && res[0]?.tintable == true)
        cancelDelayed()
        for empty in [awaitFirst({ .single(nil) }), awaitFirst({ .complete() }), awaitFirst({ .single(file) })] {
            XCTAssertTrue(empty.count == 1 && empty[0] == nil)
        }
        let (cStart, disposed) = (expectation(description: "cStart"), expectation(description: "disposed"))
        let (late, cCount) = (Atomic<(() -> Void)?>(value: nil), Atomic<Int>(value: 0))
        let cancel = EmojiFrames.loadResolved(resolve: { .single(file) }, fetch: { _, _ in Signal { sub in
            _ = late.swap { sub.putNext(bytes) }
            cStart.fulfill()
            return ActionDisposable { disposed.fulfill() }
        } }, decode: { _, d in FrameSourceLoaded(data: d, tintable: false) }, deliver: { _ in _ = cCount.modify { $0 + 1 } })
        wait(for: [cStart], timeout: 2.0)
        cancel()
        wait(for: [disposed], timeout: 2.0)
        late.with({ $0 })?()
        drain()
        XCTAssertEqual(cCount.with { $0 }, 0)
    }

    func testFirstFrameDeliversImageOnceAndBalancesOpenClose() throws {
        let source = StubSource()
        var images: [LoomPixelImage?] = []
        let request = try XCTUnwrap(EmojiFrames.firstFrame(key: "k1", width: 4, height: 4, source: source) { images.append($0) })
        XCTAssertEqual(source.openedKeys, ["k1"])
        XCTAssertEqual(source.frameCalls.count, 1)
        let call = source.frameCalls[0]
        XCTAssertTrue(call.key == "k1" && call.first == 0 && call.count == 1 && call.step == 1 && call.width == 4 && call.height == 4 && call.cache)
        let pixels = FrameSourcePixels(rowBytes: 16, bytes: Data(repeating: 255, count: 64))
        for sink in source.sinks { sink.frames(call.request, pixels: pixels) }
        for sink in source.sinks { sink.frames(call.request, pixels: pixels) }
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images[0]?.width, 4)
        XCTAssertEqual(images[0]?.height, 4)
        XCTAssertEqual(source.closedKeys, ["k1"])
        XCTAssertTrue(source.sinks.isEmpty)
        request.cancel()
        XCTAssertEqual(source.closedKeys, ["k1"])
    }

    func testFirstFrameRequiresOneCompleteRaster() {
        for (row, bytes) in [(16, 63), (16, 65), (Int.max, 64), (15, 60)] {
            let source = StubSource()
            source.syncPixels = FrameSourcePixels(rowBytes: row, bytes: Data(count: bytes))
            var results: [LoomPixelImage?] = []
            _ = EmojiFrames.firstFrame(key: "invalid", width: 4, height: 4, source: source) { results.append($0) }
            XCTAssertEqual(results.count, 1)
            XCTAssertNil(results.first ?? nil)
        }
    }

    func testFirstFrameCancelFailureAndSyncCacheHit() throws {
        let cancelSource = StubSource()
        var delivered = 0
        var handle: EmojiFirstFrameRequest? = EmojiFrames.firstFrame(key: "k2", size: CGSize(width: 4, height: 4), scale: 2, source: cancelSource) { _ in delivered += 1 }
        let reqId = try XCTUnwrap(cancelSource.frameCalls.first?.request)
        handle?.cancel()
        handle?.frames(reqId, pixels: FrameSourcePixels(rowBytes: 32, bytes: Data(repeating: 1, count: 256)))
        handle = nil
        XCTAssertNil(handle)
        XCTAssertEqual(cancelSource.closedKeys, ["k2"])
        XCTAssertTrue(cancelSource.sinks.isEmpty)
        XCTAssertEqual(delivered, 0)

        let failSource = StubSource()
        var failed: [LoomPixelImage?] = []
        let failReq = try XCTUnwrap(EmojiFrames.firstFrame(key: "k3", width: 4, height: 4, source: failSource) { failed.append($0) })
        let failId = try XCTUnwrap(failSource.frameCalls.first?.request)
        for sink in failSource.sinks { sink.framesFailed(failId, reason: .loadFailed) }
        XCTAssertEqual(failed.count, 1)
        XCTAssertNil(failed[0])
        XCTAssertEqual(failSource.closedKeys, ["k3"])
        XCTAssertTrue(failSource.sinks.isEmpty)
        withExtendedLifetime(failReq) {}

        let syncSource = StubSource()
        syncSource.syncPixels = FrameSourcePixels(rowBytes: 16, bytes: Data(repeating: 200, count: 64))
        var syncImages: [LoomPixelImage?] = []
        let syncReq = try XCTUnwrap(EmojiFrames.firstFrame(key: "k4", width: 4, height: 4, source: syncSource) { syncImages.append($0) })
        XCTAssertEqual(syncImages.count, 1)
        XCTAssertEqual(syncImages[0]?.width, 4)
        XCTAssertEqual(syncSource.openedKeys, ["k4"])
        XCTAssertEqual(syncSource.closedKeys, ["k4"])
        XCTAssertTrue(syncSource.sinks.isEmpty)
        syncReq.cancel()
        XCTAssertEqual(syncSource.closedKeys, ["k4"])
    }

    func testFilesSharesInFlightRequestAndCachesResolvedFile() {
        let sticker = makeFile(id: 73)
        var requests = 0, cancellations = 0, deliver: (() -> Void)?
        let files = EmojiFrames.Files(unusedLimit: 2, scheduleFlush: { $0() }) { ids in
            Signal { subscriber in
                requests += 1
                deliver = { subscriber.putNext([ids[0]: sticker]) }
                return ActionDisposable { cancellations += 1 }
            }
        }
        var results = [TelegramMediaFile?]()
        let first = files.load(fileId: 73).start(next: { results.append($0) })
        let second = files.load(fileId: 73).start(next: { results.append($0) })
        XCTAssertEqual(requests, 1)
        first.dispose()
        XCTAssertEqual(cancellations, 0)
        deliver?()
        second.dispose()
        XCTAssertEqual(cancellations, 1)
        files.load(fileId: 73).start(next: { results.append($0) }).dispose()
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results.allSatisfy { $0 === sticker })
    }

    func testFilesCachesMissRetriesAtThirtySecondsRefreshesSubscribersAndRespectsUnusedLimit() {
        let sticker = makeFile(id: 73)
        var time: TimeInterval = 100, requests = [Int64]()
        let files = EmojiFrames.Files(unusedLimit: 2, now: { time }, scheduleFlush: { $0() }) { ids in
            requests.append(contentsOf: ids)
            return .single(requests.count == 1 ? [:] : [ids[0]: sticker])
        }
        var first = [Int64?](), second = [Int64?]()
        let a = files.load(fileId: 73).start(next: { first.append($0?.fileId.id) })
        time = 129.99
        let b = files.load(fileId: 73).start(next: { second.append($0?.fileId.id) })
        XCTAssertEqual(requests, [73])
        XCTAssertEqual(first, [nil])
        XCTAssertEqual(second, [nil])
        time = 130.0
        let c = files.load(fileId: 73).start(next: { second.append($0?.fileId.id) })
        a.dispose(); b.dispose(); c.dispose()
        XCTAssertEqual(requests, [73, 73])
        XCTAssertEqual(first, [nil, 73])
        XCTAssertEqual(second, [nil, 73, 73])
        time = 200
        files.load(fileId: 73).start(next: { XCTAssertTrue($0 === sticker) }).dispose()
        XCTAssertEqual(requests, [73, 73])

        var missReqs = [Int64]()
        let limited = EmojiFrames.Files(unusedLimit: 1, scheduleFlush: { $0() }) { ids in
            missReqs.append(contentsOf: ids)
            return .single([:])
        }
        let miss = limited.load(fileId: 10)
        let overlapping = [miss.start(), miss.start()]
        overlapping.forEach { $0.dispose() }
        var misses = 0
        for _ in 0..<30 { miss.start(next: { if $0 == nil { misses += 1 } }).dispose() }
        XCTAssertEqual(misses, 30)
        for id: Int64 in [20, 20, 10] { limited.load(fileId: id).start().dispose() }
        XCTAssertEqual(missReqs, [10, 20, 10])
    }

    func testFilesBatchesSameFrameRequestsDeduplicatesDropsCancelledAndCancelsInFlight() {
        var batches = [[Int64]]()
        let files = EmojiFrames.Files(unusedLimit: 64) { ids in
            batches.append(ids)
            return .single(Dictionary(uniqueKeysWithValues: ids.map { ($0, self.makeFile(id: $0)) }))
        }
        var delivered: [Int64: TelegramMediaFile?] = [:]
        let done = expectation(description: "batched")
        done.expectedFulfillmentCount = 9
        var disposables: [Disposable] = []
        for id: Int64 in 1 ... 10 {
            let d = files.load(fileId: id).start(next: { delivered[id] = $0; done.fulfill() })
            if id == 5 { d.dispose() } else { disposables.append(d) }
        }
        wait(for: [done], timeout: 2)
        disposables.forEach { $0.dispose() }
        XCTAssertEqual(batches, [[1, 2, 3, 4, 6, 7, 8, 9, 10]])
        XCTAssertNil(delivered[5])
        for id: Int64 in [1, 2, 3, 4, 6, 7, 8, 9, 10] { XCTAssertEqual(delivered[id]??.fileId.id, id) }

        files.load(fileId: 42).start().dispose()
        var results = [Int64?]()
        let once = expectation(description: "once")
        let sub = files.load(fileId: 42).start(next: { results.append($0?.fileId.id); once.fulfill() })
        wait(for: [once], timeout: 2)
        sub.dispose()
        XCTAssertEqual(Array(batches.dropFirst()), [[42]])
        XCTAssertEqual(results, [42])

        var cancellations = 0
        let started = expectation(description: "started")
        let cancellable = EmojiFrames.Files(unusedLimit: 64) { _ in
            Signal { _ in
                started.fulfill()
                return ActionDisposable { cancellations += 1 }
            }
        }
        let d1 = cancellable.load(fileId: 73).start()
        let d2 = cancellable.load(fileId: 74).start()
        wait(for: [started], timeout: 2)
        d1.dispose()
        XCTAssertEqual(cancellations, 0)
        d2.dispose()
        XCTAssertEqual(cancellations, 1)
    }

    func testFilesRejoinLiveBatchAndIgnoreStaleResultsAfterRemember() {
        var flush: (() -> Void)?, batches = [[Int64]](), cancellations = 0
        let pipe = ValuePipe<[Int64: TelegramMediaFile]>()
        let files = EmojiFrames.Files(scheduleFlush: { flush = $0 }) { ids in
            batches.append(ids)
            return pipe.signal() |> afterDisposed { cancellations += 1 }
        }
        let ids = Array(Int64(1)...101), group = DisposableSet()
        let first = files.load(fileId: 1).start(next: { _ in XCTFail("cancelled") })
        for id in ids.dropFirst() { group.add(files.load(fileId: id).start()) }
        flush?()
        first.dispose()
        var received: [TelegramMediaFile?] = []
        group.add(files.load(fileId: 1).start(next: { received.append($0) }))
        flush?()
        XCTAssertEqual(batches, [ids])
        let live = makeFile(id: 2)
        files.remember(live)
        XCTAssertEqual(cancellations, 0)
        pipe.putNext([1: makeFile(id: 1), 2: makeFile(id: 2)])
        XCTAssertEqual(received.map { $0?.fileId.id }, [1])
        XCTAssertTrue(files.cached(fileId: 2) === live)
        var cached = [Int64]()
        files.load(fileIds: [1, 2, 2, 3]).start(next: { cached = $0.keys.sorted() }).dispose()
        XCTAssertEqual(cached, [1, 2])
        XCTAssertEqual(cancellations, 1)
        group.dispose()
    }

    func testFilesRememberWakesWaitingSubscribersAndAnswersSynchronously() {
        let sticker = makeFile(id: 88)
        var cancellations = 0
        let files = EmojiFrames.Files(unusedLimit: 8, scheduleFlush: { $0() }) { _ in
            Signal { _ in ActionDisposable { cancellations += 1 } }
        }
        var received: [TelegramMediaFile?] = []
        let sub = files.load(fileId: 88).start(next: { received.append($0) })
        XCTAssertTrue(received.isEmpty)
        files.remember(sticker)
        XCTAssertEqual(cancellations, 1)
        XCTAssertEqual(received.count, 1)
        XCTAssertTrue(received[0] === sticker)
        sub.dispose()
        var immediate: TelegramMediaFile?
        files.load(fileId: 88).start(next: { immediate = $0 }).dispose()
        XCTAssertTrue(immediate === sticker)
        XCTAssertTrue(files.cached(fileId: 88) === sticker)
    }
}
