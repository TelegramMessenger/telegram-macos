import Foundation
import XCTest
@testable import ImageDecodeXPC

final class ImageDecodeMainDeliveryTests: XCTestCase {
    func testReadyResultsShareOneScheduledTurn() {
        var turns: [() -> Void] = []
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 0.01, scheduleTurn: { turns.append($0) })
        var received: [Int] = []
        delivery.enqueue { received.append(1) }
        delivery.enqueue { received.append(2) }
        XCTAssertTrue(received.isEmpty)
        XCTAssertEqual(turns.count, 1)
        turns.removeFirst()()
        XCTAssertEqual(received, [1, 2])
        XCTAssertTrue(turns.isEmpty)
        delivery.enqueue { received.append(3) }
        XCTAssertEqual(turns.count, 1)
        XCTAssertEqual(received, [1, 2])
        turns.removeFirst()()
        XCTAssertEqual(received, [1, 2, 3])
        withExtendedLifetime(delivery) {}
    }

    func testTurnBudgetDefersRemainingCallbacks() {
        var turns: [() -> Void] = []
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 0.0001, scheduleTurn: { turns.append($0) })
        var received: [Int] = []
        delivery.enqueue {
            received.append(1)
            let until = ProcessInfo.processInfo.systemUptime + 0.001
            while ProcessInfo.processInfo.systemUptime < until {}
        }
        delivery.enqueue { received.append(2) }
        turns.removeFirst()()
        XCTAssertEqual(received, [1])
        XCTAssertEqual(turns.count, 1)
        turns.removeFirst()()
        XCTAssertEqual(received, [1, 2])
        XCTAssertTrue(turns.isEmpty)
        withExtendedLifetime(delivery) {}
    }

    func testMainThreadCachedDeliveryStaysInline() {
        XCTAssertTrue(Thread.isMainThread)
        let delivery = ImageDecodeMainDelivery()
        var delivered = false
        delivery.deliver {
            delivered = true
        }
        XCTAssertTrue(delivered)
    }

    func testCallbackLimitIncludesCallbacksEnqueuedDuringDelivery() {
        var turns: [() -> Void] = []
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 1, maximumCallbacksPerTurn: 2, scheduleTurn: { turns.append($0) })
        var received: [Int] = []
        delivery.enqueue {
            received.append(1)
            delivery.enqueue { received.append(3) }
        }
        delivery.enqueue { received.append(2) }
        turns.removeFirst()()
        XCTAssertEqual(received, [1, 2])
        XCTAssertEqual(turns.count, 1)
        turns.removeFirst()()
        XCTAssertEqual(received, [1, 2, 3])
        XCTAssertTrue(turns.isEmpty)
    }

    func testCallbackLimitCrossesRunLoopBoundary() {
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 1, maximumCallbacksPerTurn: 2)
        let finished = expectation(description: "limited callbacks delivered")
        var turn = 0
        var publishedTurns: [Int] = []
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeSources.rawValue, true, 0) { _, _ in
            turn += 1
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        for index in 0..<5 {
            delivery.enqueue {
                publishedTurns.append(turn)
                if index == 4 { finished.fulfill() }
            }
        }
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(publishedTurns[0], publishedTurns[1])
        XCTAssertGreaterThan(publishedTurns[2], publishedTurns[1])
        XCTAssertEqual(publishedTurns[2], publishedTurns[3])
        XCTAssertGreaterThan(publishedTurns[4], publishedTurns[3])
    }

    func testBurstCoalescesWithoutReordering() {
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 0.01)
        let finished = expectation(description: "burst delivered")
        var received: [Int] = []
        for index in 0..<60 {
            delivery.enqueue {
                XCTAssertTrue(Thread.isMainThread)
                received.append(index)
                if received.count == 60 { finished.fulfill() }
            }
        }
        XCTAssertTrue(received.isEmpty)
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(received, Array(0..<60))
        withExtendedLifetime(delivery) {}
    }

    func testBudgetOverflowCrossesRunLoopBoundaryBeforeNextImage() {
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 0.0001)
        let finished = expectation(description: "overflow delivered")
        var turns = 0
        var firstTurn: Int?
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeSources.rawValue, true, 0) { _, _ in
            turns += 1
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        delivery.enqueue {
            firstTurn = turns
            let until = ProcessInfo.processInfo.systemUptime + 0.001
            while ProcessInfo.processInfo.systemUptime < until {}
        }
        delivery.enqueue {
            XCTAssertGreaterThan(turns, firstTurn!)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2)
        withExtendedLifetime(delivery) {}
    }

    func testReadyResultPublishesAtNextRunLoopBoundary() {
        let delivery = ImageDecodeMainDelivery()
        let finished = expectation(description: "first available turn publishes")
        var delivered = false
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 0) { _, _ in
            XCTAssertTrue(delivered)
            finished.fulfill()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        delivery.enqueue { delivered = true }
        XCTAssertFalse(delivered)
        wait(for: [finished], timeout: 2)
        withExtendedLifetime(delivery) {}
    }

    func testPendingTurnDoesNotRetainDelivery() {
        weak var weakDelivery: ImageDecodeMainDelivery?
        var delivered = false
        autoreleasepool {
            let delivery = ImageDecodeMainDelivery()
            weakDelivery = delivery
            delivery.enqueue { delivered = true }
        }
        XCTAssertNil(weakDelivery)
        let finished = expectation(description: "pending turn drained")
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 0) { _, _ in
            finished.fulfill()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        CFRunLoopWakeUp(CFRunLoopGetMain())
        wait(for: [finished], timeout: 2)
        XCTAssertFalse(delivered)
    }

    func testEnqueueDuringDeliveryPreservesOrder() {
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 0.01)
        let finished = expectation(description: "nested delivery")
        var received: [Int] = []
        delivery.enqueue {
            received.append(1)
            delivery.enqueue {
                received.append(3)
                finished.fulfill()
            }
        }
        delivery.enqueue { received.append(2) }
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(received, [1, 2, 3])
        withExtendedLifetime(delivery) {}
    }

    func testOverflowReturnsFromRunLoopAfterHandlingSource() {
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 1, maximumCallbacksPerTurn: 2)
        let mode = CFRunLoopMode("ImageDecodeMainDeliverySourceTest" as CFString)
        CFRunLoopAddCommonMode(CFRunLoopGetMain(), mode)
        var received: [Int] = []
        for index in 0..<5 {
            delivery.enqueue { received.append(index) }
        }
        XCTAssertEqual(CFRunLoopRunInMode(mode, 1, true), .handledSource)
        XCTAssertEqual(received, [0, 1])
        XCTAssertEqual(CFRunLoopRunInMode(mode, 1, true), .handledSource)
        XCTAssertEqual(received, [0, 1, 2, 3])
        XCTAssertEqual(CFRunLoopRunInMode(mode, 1, true), .handledSource)
        XCTAssertEqual(received, [0, 1, 2, 3, 4])
        withExtendedLifetime(delivery) {}
    }

    func testWorkerEnqueueDuringSourceDeliveryDoesNotLoseWakeup() {
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 1, maximumCallbacksPerTurn: 2)
        let finished = expectation(description: "worker delivery")
        let worker = DispatchQueue(label: "ImageDecodeMainDeliveryTests.worker")
        var received: [Int] = []
        delivery.enqueue {
            received.append(0)
            worker.sync {
                for index in 2..<60 {
                    delivery.enqueue {
                        received.append(index)
                        if index == 59 { finished.fulfill() }
                    }
                }
            }
        }
        delivery.enqueue { received.append(1) }
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(received, Array(0..<60))
        withExtendedLifetime(delivery) {}
    }

    func testTeardownRemovesSignaledRunLoopSource() {
        let mode = CFRunLoopMode("ImageDecodeMainDeliveryTeardownTest" as CFString)
        CFRunLoopAddCommonMode(CFRunLoopGetMain(), mode)
        var delivered = false
        weak var weakDelivery: ImageDecodeMainDelivery?
        autoreleasepool {
            let delivery = ImageDecodeMainDelivery()
            weakDelivery = delivery
            delivery.enqueue { delivered = true }
        }
        XCTAssertNil(weakDelivery)
        XCTAssertEqual(CFRunLoopRunInMode(mode, 0.001, true), .timedOut)
        XCTAssertFalse(delivered)
    }
}
