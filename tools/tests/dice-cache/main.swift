import Foundation
import SwiftSignalKit

func check(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() {
        fatalError(message)
    }
}

func makeFiles(_ count: Int, size: Int, available: Bool, box: MediaBox, tracker: PayloadTracker) -> [EmojiFile] {
    return (0..<count).map { index in
        let id = "file-\(index)"
        box.resources[id] = ResourceFixture(count: size, byte: UInt8(index % 255), available: available, tracker: tracker)
        return ("symbol-\(index)", TelegramMediaFile(id: id, stickerReference: index % 2 == 0 ? "pack" : nil))
    }
}

func testDemandDeliveryAndBound() {
    let queue = Queue(name: "dice-demand-test")
    let tracker = PayloadTracker()
    let box = MediaBox()
    let files = makeFiles(300, size: 60 * 1024, available: true, box: box, tracker: tracker)
    let cache = DicePayloadCache()
    let unused = emojiPayloadData(files: files, mediaBox: box, cache: cache, queue: queue)
    check(box.resources.values.allSatisfy { $0.reads == 0 }, "Constructing a payload signal read the warm catalog")
    check(cache.retainedByteCount == 0, "Warm catalog cached payload bytes")

    var delivered = 0
    var maxRetainedBytes = 0
    for start in stride(from: 0, to: files.count, by: 21) {
        let requested = Array(files[start..<min(start + 21, files.count)])
        let disposable = emojiPayloadData(files: requested, mediaBox: box, cache: cache, queue: queue).start(next: { values in
            check(values.map { $0.0 } == requested.map { $0.0 }, "Slot/dice ordering changed")
            for value in values {
                let fixture = box.resources[value.2.resource.id.stringRepresentation]!
                check(value.1?.count == fixture.count, "Requested data was not delivered")
                check(value.1?.first == fixture.byte, "Payload contents changed")
            }
            delivered += values.count
        })
        queue.sync {}
        disposable.dispose()
        queue.sync {}
        check(cache.retainedByteCount <= 4 * 1024 * 1024, "Payload cache exceeded 4 MiB")
        check(tracker.bytes == cache.retainedByteCount, "A signal retained payloads outside the cache")
        maxRetainedBytes = max(maxRetainedBytes, tracker.bytes)
    }
    check(delivered == 300, "Some requested catalog files were never delivered")
    check(box.references.contains { $0.stickerPack == "pack" }, "Sticker pack fetch reference was lost")
    check(box.references.contains { $0.stickerPack == nil }, "Standalone fetch reference was lost")
    cache.removeAll()
    check(tracker.bytes == 0, "Catalog or subscriptions retained Data after purge")
    withExtendedLifetime(unused) {}
    print("PASS demand_delivery_and_bound: catalog=0 bytes; delivered=\(delivered); peak retained=\(maxRetainedBytes) / 4194304 bytes; purge=\(tracker.bytes)")
}

func testWarmReuseAndOversizedDelivery() {
    let queue = Queue(name: "dice-reuse-test")
    let tracker = PayloadTracker()
    let box = MediaBox()
    let files = makeFiles(1, size: 64 * 1024, available: true, box: box, tracker: tracker)
    let cache = DicePayloadCache()
    for _ in 0..<2 {
        let disposable = emojiPayloadData(files: files, mediaBox: box, cache: cache, queue: queue).start(next: { values in
            check(values[0].1?.count == 64 * 1024, "Warm payload delivery failed")
        })
        queue.sync {}
        disposable.dispose()
        queue.sync {}
    }
    check(box.resources["file-0"]!.reads == 1, "Warm cache read the same resource twice")
    cache.removeAll()
    box.resources["file-0"] = ResourceFixture(count: 5 * 1024 * 1024, byte: 7, available: true, tracker: tracker)
    let disposable = emojiPayloadData(files: files, mediaBox: box, cache: cache, queue: queue).start(next: { values in
        check(values[0].1?.count == 5 * 1024 * 1024, "Oversized resource was not delivered")
    })
    queue.sync {}
    check(cache.retainedByteCount == 0 && tracker.bytes == 0, "Oversized data was retained")
    disposable.dispose()
    queue.sync {}
    print("PASS warm_reuse_and_oversized_delivery")
}

func testLiveSubscriptionRetention() {
    let queue = Queue(name: "dice-live-retention-test")
    let tracker = PayloadTracker()
    let box = MediaBox()
    let files = makeFiles(21, size: 256 * 1024, available: true, box: box, tracker: tracker)
    box.resources["file-20"]!.available = false
    let cache = DicePayloadCache(idleTimeout: 0.05, sweepInterval: 0.01)
    var delivered = false
    let disposable = emojiPayloadData(files: files, mediaBox: box, cache: cache, queue: queue).start(next: { values in
        delivered = values.filter { $0.1 != nil }.count == 20
    })
    queue.sync {}
    check(delivered, "Live partial pack was not delivered")
    check(tracker.bytes == cache.retainedByteCount, "Live combineLatest retained payloads outside the cache")
    check(tracker.bytes <= 4 * 1024 * 1024, "Live partial pack exceeded byte budget")
    let expired = DispatchSemaphore(value: 0)
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
        check(tracker.bytes == 0, "Live subscription kept payloads after idle expiry")
        expired.signal()
    }
    check(expired.wait(timeout: .now() + 2) == .success, "Live expiry timed out")
    queue.sync {
        check(!box.resources["file-20"]!.subscribers.isEmpty, "Retention test did not keep its pending subscription alive")
    }
    disposable.dispose()
    queue.sync {}
    print("PASS live_combine_latest_retains_zero_payload_bytes_after_idle")
}

func testDownloadAndCancellation() {
    let queue = Queue(name: "dice-download-test")
    let tracker = PayloadTracker()
    let box = MediaBox()
    let files = makeFiles(21, size: 32 * 1024, available: false, box: box, tracker: tracker)
    let cache = DicePayloadCache()
    var deliveries = 0
    var completeDeliveries = 0
    let disposable = emojiPayloadData(files: files, mediaBox: box, cache: cache, queue: queue).start(next: { values in
        deliveries += 1
        check(values.count == 21, "Incomplete downloads dropped metadata or reordered slots")
        check(values.map { $0.0 } == files.map { $0.0 }, "Metadata order changed")
        if values.allSatisfy({ $0.1 != nil }) {
            completeDeliveries += 1
        }
    })
    queue.sync {
        check(box.resources.values.reduce(0, { $0 + $1.activeFetches }) == 21, "Demand fetches were not started")
        for file in files {
            box.complete(file.1.resource.id.stringRepresentation)
        }
    }
    check(completeDeliveries == 1, "Downloaded data was not delivered")
    disposable.dispose()
    queue.sync {}
    cache.removeAll()
    check(tracker.bytes == 0, "Completed resource pipeline retained payload data")

    for fixture in box.resources.values {
        fixture.available = false
    }
    let cancelled = emojiPayloadData(files: files, mediaBox: box, cache: cache, queue: queue).start(next: { _ in deliveries += 1 })
    queue.sync {}
    cancelled.dispose()
    queue.sync {
        check(box.resources.values.allSatisfy { $0.activeFetches == 0 && $0.subscribers.isEmpty }, "Cancellation left demand fetches or subscriptions alive")
    }
    let previous = deliveries
    queue.sync {
        box.complete("file-0")
    }
    check(deliveries == previous, "Disposed request received downloaded data")
    print("PASS pending_download_delivery_and_cancellation")
}

func testDiskEvictionAndMetadataTakeOne() {
    let queue = Queue(name: "dice-refetch-test")
    let tracker = PayloadTracker()
    let box = MediaBox()
    let files = makeFiles(1, size: 32 * 1024, available: true, box: box, tracker: tracker)
    let cache = DicePayloadCache()
    let first = emojiPayloadData(files: files, mediaBox: box, cache: cache, queue: queue).start()
    queue.sync {}
    first.dispose()
    queue.sync {}
    cache.removeAll()
    box.resources["file-0"]!.available = false
    box.completeFetches = true
    var delivered = false
    let restored = emojiPayloadData(files: files, mediaBox: box, cache: cache, queue: queue).start(next: { values in
        delivered = delivered || values[0].1 != nil
    })
    queue.sync {}
    check(delivered, "Disk eviction could not refetch and deliver")
    restored.dispose()
    queue.sync {}
    cache.removeAll()
    box.resources["file-0"]!.available = false
    box.completeFetches = false
    var metadataDelivered = false
    let metadata = (emojiPayloadData(files: files, mediaBox: box, cache: cache, queue: queue) |> take(1)).start(next: { values in
        metadataDelivered = values.first?.2 === files[0].1
    })
    queue.sync {}
    check(metadataDelivered, "Metadata-only take(1) consumer lost files")
    metadata.dispose()
    queue.sync {}
    check(box.resources["file-0"]!.activeFetches == 0, "Metadata-only take(1) leaked fetch")
    print("PASS disk_eviction_refetch_and_metadata_take_one")
}

func testIdleExpiryAndLRU() {
    let tracker = PayloadTracker()
    let cache = DicePayloadCache(byteLimit: 2048, idleTimeout: 0.05, sweepInterval: 0.01)
    _ = cache.value(forKey: "first", load: { tracker.data(count: 1024, byte: 1) })
    _ = cache.value(forKey: "second", load: { tracker.data(count: 1024, byte: 2) })
    _ = cache.value(forKey: "first", load: { fatalError("LRU touch missed") })
    _ = cache.value(forKey: "third", load: { tracker.data(count: 1024, byte: 3) })
    var evicted = false
    _ = cache.value(forKey: "second", load: { evicted = true; return nil })
    check(evicted, "Least recently used payload was not evicted")
    let expired = DispatchSemaphore(value: 0)
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
        check(tracker.bytes == 0, "Idle timer did not release bytes without another request")
        expired.signal()
    }
    check(expired.wait(timeout: .now() + 2) == .success, "Idle expiry timed out")
    check(cache.retainedByteCount == 0, "Idle accounting did not clear")
    print("PASS idle_expiry_without_access_and_lru")
}

func testClearDuringReadAndTimerLifetime() {
    let cache = DicePayloadCache()
    let tracker = PayloadTracker()
    let reading = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    let complete = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        _ = cache.value(forKey: "slow", load: {
            reading.signal()
            resume.wait()
            return tracker.data(count: 1024, byte: 1)
        })
        complete.signal()
    }
    check(reading.wait(timeout: .now() + 2) == .success, "Read never began")
    cache.removeAll()
    resume.signal()
    check(complete.wait(timeout: .now() + 2) == .success, "Read never completed")
    check(cache.retainedByteCount == 0 && tracker.bytes == 0, "Clear was undone by an in-flight read")
    weak var released: DicePayloadCache?
    autoreleasepool {
        let temporary = DicePayloadCache()
        _ = temporary.value(forKey: "timer", load: { tracker.data(count: 1024, byte: 1) })
        released = temporary
    }
    check(released == nil && tracker.bytes == 0, "Idle timer retained its cache")
    print("PASS clear_during_read_and_timer_lifetime")
}

func testCancelBeforeQueuedRead() {
    let queue = Queue(name: "dice-cancel-queued-test")
    let tracker = PayloadTracker()
    let box = MediaBox()
    let files = makeFiles(1, size: 32 * 1024, available: true, box: box, tracker: tracker)
    let cache = DicePayloadCache()
    let blocked = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    queue.queue.async {
        blocked.signal()
        resume.wait()
    }
    check(blocked.wait(timeout: .now() + 2) == .success, "Resource queue did not block")
    let disposable = emojiPayloadData(files: files, mediaBox: box, cache: cache, queue: queue).start(next: { _ in
        fatalError("Cancelled queued request delivered data")
    })
    disposable.dispose()
    resume.signal()
    queue.sync {}
    check(box.resources["file-0"]!.reads == 0 && box.resources["file-0"]!.fetches == 0, "Cancelled queued request still performed I/O")
    print("PASS cancelled_queued_request_does_not_read_or_fetch")
}

testDemandDeliveryAndBound()
testWarmReuseAndOversizedDelivery()
testLiveSubscriptionRetention()
testDownloadAndCancellation()
testDiskEvictionAndMetadataTakeOne()
testIdleExpiryAndLRU()
testClearDuringReadAndTimerLifetime()
testCancelBeforeQueuedRead()
