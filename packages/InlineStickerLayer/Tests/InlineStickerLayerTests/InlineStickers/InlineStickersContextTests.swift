import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import InlineStickerLayer

final class InlineStickersContextTests: XCTestCase {
    private func file(_ id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [], alternativeRepresentations: [])
    }

    func testStatusAndNormalSubscribersShareTheRequestAndCachedFile() {
        let sticker = file(73)
        var requests = 0
        var cancellations = 0
        var deliver: (() -> Void)?
        let context = InlineStickersContext(unusedLimit: 2) { id in
            Signal { subscriber in
                requests += 1
                deliver = { subscriber.putNext([id: sticker]) }
                return ActionDisposable { cancellations += 1 }
            }
        }
        var results = [TelegramMediaFile?]()
        let normal = context.load(fileId: 73).start(next: { results.append($0) })
        let status = context.load(fileId: 73, checkStatus: true).start(next: { results.append($0) })
        XCTAssertEqual(requests, 1)
        normal.dispose()
        XCTAssertEqual(cancellations, 0)
        deliver?()
        status.dispose()
        XCTAssertEqual(cancellations, 1)
        context.load(fileId: 73).start(next: { results.append($0) }).dispose()
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results.allSatisfy { $0 === sticker })
    }

    func testStatusAndNormalRebindsShareTheMissDeadline() {
        let sticker = file(73)
        var time: TimeInterval = 100
        var requests = 0
        let context = InlineStickersContext(unusedLimit: 2, now: { time }) { id in
            requests += 1
            return .single(requests == 1 ? [:] : [id: sticker])
        }
        var results = [Int64?]()
        for (instant, status) in [(100.0, true), (129.99, false), (130.0, false), (130.01, true)] {
            time = instant
            context.load(fileId: 73, checkStatus: status).start(next: { results.append($0?.fileId.id) }).dispose()
        }
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(results, [nil, nil, 73, 73])
    }

    func testMissingFileStaysCachedAcrossPanelRebinds() {
        var requests = 0
        let context = InlineStickersContext(unusedLimit: 2) { _ in
            requests += 1
            return .single([:])
        }
        var misses = 0
        for _ in 0 ..< 30 {
            let subscription = context.load(fileId: 73).start(next: { if $0 == nil { misses += 1 } })
            subscription.dispose()
        }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(misses, 30)
    }

    func testMissingFileRetriesAtThirtySecondsAndCachesSuccess() {
        let sticker = file(73)
        var time: TimeInterval = 100
        var requests = [Int64]()
        let context = InlineStickersContext(unusedLimit: 2, now: { time }) { id in
            requests.append(id)
            return .single(requests.count == 1 ? [:] : [id: sticker])
        }
        var results = [TelegramMediaFile?]()
        for instant in [100.0, 129.99, 130.0, 200.0] {
            time = instant
            let subscription = context.load(fileId: 73).start(next: { results.append($0) })
            subscription.dispose()
        }
        XCTAssertEqual(requests, [73, 73])
        XCTAssertEqual(results.map { $0?.fileId.id }, [nil, nil, 73, 73])
        XCTAssertTrue(results.last.flatMap { $0 } === sticker)
    }

    func testMissExpiresWhileObservedAndRefreshesBothSubscribers() {
        let sticker = file(73)
        var time: TimeInterval = 100
        var requests = 0
        let context = InlineStickersContext(unusedLimit: 2, now: { time }) { id in
            requests += 1
            return .single(requests == 1 ? [:] : [id: sticker])
        }
        var first = [Int64?]()
        var second = [Int64?]()
        let initial = context.load(fileId: 73).start(next: { first.append($0?.fileId.id) })
        time += 31
        let next = context.load(fileId: 73).start(next: { second.append($0?.fileId.id) })
        initial.dispose()
        next.dispose()
        XCTAssertEqual(first, [nil, 73])
        XCTAssertEqual(second, [73])
        XCTAssertEqual(requests, 2)
    }

    func testMissUsesTheSameUnusedLimitAsFiles() {
        var requests = [Int64]()
        let context = InlineStickersContext(unusedLimit: 1) { id in
            requests.append(id)
            return .single([:])
        }
        for id: Int64 in [10, 10, 20, 20, 10] {
            context.load(fileId: id).start().dispose()
        }
        XCTAssertEqual(requests, [10, 20, 10])
    }

    func testOverlappingSubscribersShareTheMissAfterTheLastOneLeaves() {
        var requests = 0
        let context = InlineStickersContext(unusedLimit: 2) { _ in
            requests += 1
            return .single([:])
        }
        var misses = 0
        let load = context.load(fileId: 42)
        let first = load.start(next: { if $0 == nil { misses += 1 } })
        let second = load.start(next: { if $0 == nil { misses += 1 } })
        first.dispose()
        let third = load.start(next: { if $0 == nil { misses += 1 } })
        XCTAssertEqual(misses, 3)
        XCTAssertEqual(requests, 1)
        second.dispose()
        third.dispose()
        let next = load.start(next: { if $0 == nil { misses += 1 } })
        next.dispose()
        XCTAssertEqual(misses, 4)
        XCTAssertEqual(requests, 1)
    }

    func testConcurrentLoadsBatchIntoSingleResolveCallAndDropCancelledBeforeFlush() {
        var batches = [[Int64]]()
        let context = InlineStickersContext.batched(unusedLimit: 64) { ids in
            batches.append(ids)
            var result: [Int64: TelegramMediaFile] = [:]
            for id in ids {
                result[id] = self.file(id)
            }
            return .single(result)
        }
        var delivered: [Int64: TelegramMediaFile?] = [:]
        let done = expectation(description: "batched deliveries")
        done.expectedFulfillmentCount = 9
        var disposables: [Disposable] = []
        for id: Int64 in 1 ... 10 {
            let d = context.load(fileId: id).start(next: { value in
                delivered[id] = value
                done.fulfill()
            })
            if id == 5 {
                d.dispose()
            } else {
                disposables.append(d)
            }
        }
        wait(for: [done], timeout: 2)
        disposables.forEach { $0.dispose() }
        XCTAssertEqual(batches, [[1, 2, 3, 4, 6, 7, 8, 9, 10]])
        XCTAssertEqual(delivered.count, 9)
        XCTAssertNil(delivered[5])
        for id: Int64 in [1, 2, 3, 4, 6, 7, 8, 9, 10] {
            XCTAssertEqual(delivered[id]??.fileId.id, id)
        }
    }

    func testBatchedResubscribeBeforeFlushDeduplicatesIdsAndDeliversOnce() {
        var batches = [[Int64]]()
        let context = InlineStickersContext.batched(unusedLimit: 64) { ids in
            batches.append(ids)
            var result: [Int64: TelegramMediaFile] = [:]
            for id in ids {
                result[id] = self.file(id)
            }
            return .single(result)
        }
        let first = context.load(fileId: 42).start()
        first.dispose()
        var deliveries = 0
        let done = expectation(description: "single delivery")
        let second = context.load(fileId: 42).start(next: { value in
            XCTAssertEqual(value?.fileId.id, 42)
            deliveries += 1
            if deliveries == 1 {
                done.fulfill()
            }
        })
        wait(for: [done], timeout: 2)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        second.dispose()
        XCTAssertEqual(batches, [[42]])
        XCTAssertEqual(deliveries, 1)
    }

    func testBatchedInFlightRequestCancelsWhenAllSubscribersDispose() {
        var cancellations = 0
        let started = expectation(description: "batch started")
        let context = InlineStickersContext.batched(unusedLimit: 64) { _ in
            Signal { _ in
                started.fulfill()
                return ActionDisposable {
                    cancellations += 1
                }
            }
        }
        let first = context.load(fileId: 73).start()
        let second = context.load(fileId: 74).start()
        wait(for: [started], timeout: 2)
        first.dispose()
        XCTAssertEqual(cancellations, 0)
        second.dispose()
        XCTAssertEqual(cancellations, 1)
    }

}
