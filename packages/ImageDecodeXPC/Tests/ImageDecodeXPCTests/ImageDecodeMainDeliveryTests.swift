import Foundation
import XCTest
@testable import ImageDecodeXPC

final class ImageDecodeMainDeliveryTests: XCTestCase {
    private func spin(_ seconds: TimeInterval = 0.001) {
        let until = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < until {}
    }

    private func withRunLoopObserver(_ activity: CFRunLoopActivity, repeats: Bool = true, _ handler: @escaping () -> Void, body: () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, activity.rawValue, repeats, 0) { _, _ in handler() }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        body()
    }

    func testScheduledTurnsBudgetLimitInlineDeliveryAndOrder() {
        var turns: [() -> Void] = [], received: [Int] = []
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 0.01, scheduleTurn: { turns.append($0) })
        delivery.enqueue { received.append(1) }
        delivery.enqueue { received.append(2) }
        XCTAssertTrue(received.isEmpty)
        XCTAssertEqual(turns.count, 1)
        turns.removeFirst()()
        XCTAssertEqual(received, [1, 2])
        XCTAssertTrue(turns.isEmpty)
        delivery.enqueue { received.append(3) }
        delivery.deliver { received.append(4) }
        XCTAssertEqual(turns.count, 1)
        XCTAssertEqual(received, [1, 2])
        turns.removeFirst()()
        XCTAssertEqual(received, [1, 2, 3, 4])

        XCTAssertTrue(Thread.isMainThread)
        var inlineDelivered = false
        ImageDecodeMainDelivery().deliver { inlineDelivered = true }
        XCTAssertTrue(inlineDelivered)

        var budgetTurns: [() -> Void] = [], budgetReceived: [Int] = []
        let budgeted = ImageDecodeMainDelivery(maximumTurnWork: 0.0001, scheduleTurn: { budgetTurns.append($0) })
        budgeted.enqueue { budgetReceived.append(1); self.spin() }
        budgeted.enqueue { budgetReceived.append(2) }
        budgetTurns.removeFirst()()
        XCTAssertEqual(budgetReceived, [1])
        XCTAssertEqual(budgetTurns.count, 1)
        budgetTurns.removeFirst()()
        XCTAssertEqual(budgetReceived, [1, 2])
        XCTAssertTrue(budgetTurns.isEmpty)

        var limitTurns: [() -> Void] = [], limitReceived: [Int] = []
        let limited = ImageDecodeMainDelivery(maximumTurnWork: 1, maximumCallbacksPerTurn: 2, scheduleTurn: { limitTurns.append($0) })
        limited.enqueue { limitReceived.append(1); limited.enqueue { limitReceived.append(3) } }
        limited.enqueue { limitReceived.append(2) }
        limitTurns.removeFirst()()
        XCTAssertEqual(limitReceived, [1, 2])
        XCTAssertEqual(limitTurns.count, 1)
        limitTurns.removeFirst()()
        XCTAssertEqual(limitReceived, [1, 2, 3])
        XCTAssertTrue(limitTurns.isEmpty)
        withExtendedLifetime((delivery, budgeted, limited)) {}
    }

    func testRunLoopBoundariesBurstCoalescingNestedAndWorkerEnqueue() {
        let limited = ImageDecodeMainDelivery(maximumTurnWork: 1, maximumCallbacksPerTurn: 2)
        let limitedDone = expectation(description: "limited callbacks")
        var turn = 0, publishedTurns: [Int] = []
        withRunLoopObserver(.beforeSources, { turn += 1 }) {
            for index in 0 ..< 5 { limited.enqueue { publishedTurns.append(turn); if index == 4 { limitedDone.fulfill() } } }
            wait(for: [limitedDone], timeout: 2)
        }
        XCTAssertEqual(publishedTurns[0], publishedTurns[1])
        XCTAssertGreaterThan(publishedTurns[2], publishedTurns[1])
        XCTAssertEqual(publishedTurns[2], publishedTurns[3])
        XCTAssertGreaterThan(publishedTurns[4], publishedTurns[3])

        let burst = ImageDecodeMainDelivery(maximumTurnWork: 0.01)
        let burstDone = expectation(description: "burst")
        var burstReceived: [Int] = []
        for index in 0 ..< 60 { burst.enqueue { XCTAssertTrue(Thread.isMainThread); burstReceived.append(index); if burstReceived.count == 60 { burstDone.fulfill() } } }
        XCTAssertTrue(burstReceived.isEmpty)
        wait(for: [burstDone], timeout: 2)
        XCTAssertEqual(burstReceived, Array(0 ..< 60))

        let overflow = ImageDecodeMainDelivery(maximumTurnWork: 0.0001)
        let overflowDone = expectation(description: "overflow")
        var turns = 0, firstTurn: Int?
        withRunLoopObserver(.beforeSources, { turns += 1 }) {
            overflow.enqueue { firstTurn = turns; self.spin() }
            overflow.enqueue { XCTAssertGreaterThan(turns, firstTurn!); overflowDone.fulfill() }
            wait(for: [overflowDone], timeout: 2)
        }

        let ready = ImageDecodeMainDelivery()
        let readyDone = expectation(description: "next boundary")
        var delivered = false
        withRunLoopObserver(.beforeWaiting, repeats: false, { XCTAssertTrue(delivered); readyDone.fulfill() }) {
            ready.enqueue { delivered = true }
            XCTAssertFalse(delivered)
            wait(for: [readyDone], timeout: 2)
        }

        let nested = ImageDecodeMainDelivery(maximumTurnWork: 0.01)
        let nestedDone = expectation(description: "nested")
        var nestedReceived: [Int] = []
        nested.enqueue { nestedReceived.append(1); nested.enqueue { nestedReceived.append(3); nestedDone.fulfill() } }
        nested.enqueue { nestedReceived.append(2) }
        wait(for: [nestedDone], timeout: 2)
        XCTAssertEqual(nestedReceived, [1, 2, 3])

        let workerDelivery = ImageDecodeMainDelivery(maximumTurnWork: 1, maximumCallbacksPerTurn: 2)
        let workerDone = expectation(description: "worker delivery")
        let worker = DispatchQueue(label: "ImageDecodeMainDeliveryTests.worker")
        var workerReceived: [Int] = []
        workerDelivery.enqueue {
            workerReceived.append(0)
            worker.sync { for i in 2 ..< 60 { workerDelivery.enqueue { workerReceived.append(i); if i == 59 { workerDone.fulfill() } } } }
        }
        workerDelivery.enqueue { workerReceived.append(1) }
        wait(for: [workerDone], timeout: 2)
        XCTAssertEqual(workerReceived, Array(0 ..< 60))
        withExtendedLifetime((limited, burst, overflow, ready, nested, workerDelivery)) {}
    }

    func testRunLoopSourceOverflowAndDeinitTeardown() {
        let mode = CFRunLoopMode("ImageDecodeMainDeliverySourceTest" as CFString)
        CFRunLoopAddCommonMode(CFRunLoopGetMain(), mode)
        let delivery = ImageDecodeMainDelivery(maximumTurnWork: 1, maximumCallbacksPerTurn: 2)
        var received: [Int] = []
        for index in 0 ..< 5 { delivery.enqueue { received.append(index) } }
        for expected in [[0, 1], [0, 1, 2, 3], [0, 1, 2, 3, 4]] {
            XCTAssertEqual(CFRunLoopRunInMode(mode, 1, true), .handledSource)
            XCTAssertEqual(received, expected)
        }
        withExtendedLifetime(delivery) {}

        weak var weakDelivery: ImageDecodeMainDelivery?
        var delivered = false
        autoreleasepool {
            let temp = ImageDecodeMainDelivery(); weakDelivery = temp
            temp.enqueue { delivered = true }
        }
        XCTAssertNil(weakDelivery)
        let drained = expectation(description: "pending turn drained")
        withRunLoopObserver(.beforeWaiting, repeats: false, { drained.fulfill() }) {
            CFRunLoopWakeUp(CFRunLoopGetMain())
            wait(for: [drained], timeout: 2)
        }
        XCTAssertFalse(delivered)

        let teardownMode = CFRunLoopMode("ImageDecodeMainDeliveryTeardownTest" as CFString)
        CFRunLoopAddCommonMode(CFRunLoopGetMain(), teardownMode)
        var afterTeardown = false
        weak var weakTeardown: ImageDecodeMainDelivery?
        autoreleasepool {
            let temp = ImageDecodeMainDelivery(); weakTeardown = temp
            temp.enqueue { afterTeardown = true }
        }
        XCTAssertNil(weakTeardown)
        XCTAssertEqual(CFRunLoopRunInMode(teardownMode, 0.001, true), .timedOut)
        XCTAssertFalse(afterTeardown)
    }
}
