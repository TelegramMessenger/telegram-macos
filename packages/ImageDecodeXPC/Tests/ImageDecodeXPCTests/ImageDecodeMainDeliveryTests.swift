import Foundation
import XCTest
@testable import ImageDecodeXPC

final class ImageDecodeMainDeliveryTests: XCTestCase {
    private func spin(_ seconds: TimeInterval = 0.001) {
        let until = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < until {}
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

    func testBurstNestedAndWorkerCallbacksKeepTheirOrder() {
        let burst = ImageDecodeMainDelivery(maximumTurnWork: 0.01)
        let burstDone = expectation(description: "burst")
        var burstReceived: [Int] = []
        for index in 0 ..< 60 { burst.enqueue { XCTAssertTrue(Thread.isMainThread); burstReceived.append(index); if burstReceived.count == 60 { burstDone.fulfill() } } }
        XCTAssertTrue(burstReceived.isEmpty)
        wait(for: [burstDone], timeout: 2)
        XCTAssertEqual(burstReceived, Array(0 ..< 60))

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
        withExtendedLifetime((burst, nested, workerDelivery)) {}
    }
}
