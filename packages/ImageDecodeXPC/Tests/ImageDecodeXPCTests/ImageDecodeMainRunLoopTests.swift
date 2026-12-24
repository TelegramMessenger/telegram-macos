import Foundation
import XCTest
@testable import ImageDecodeXPC

final class ImageDecodeMainRunLoopTests: XCTestCase {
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

    func testTurnsFollowRunLoopBoundaries() {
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

        withExtendedLifetime((limited, overflow, ready)) {}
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
