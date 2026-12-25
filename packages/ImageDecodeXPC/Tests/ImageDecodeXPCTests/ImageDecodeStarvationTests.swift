import XCTest
@testable import ImageDecodeXPC

final class ImageDecodeStarvationTests: XCTestCase {
    func testTwoHundredGlobalSynchronousDecodesCompleteWithoutPoolStarvation() {
        withFakeClient(FakeImageDecodeService(holding: true)) { client, service in
            let done = expectation(description: "200 sync decodes"); done.expectedFulfillmentCount = 200
            let successes = Locked(0)
            let start = ProcessInfo.processInfo.systemUptime
            for index in 0 ..< 200 {
                DispatchQueue.global(qos: .userInitiated).async {
                    if client.decodeSynchronously(Data([UInt8(index)]), isCancelled: { ProcessInfo.processInfo.systemUptime - start > 8 })?.image != nil {
                        successes.withLock { $0 += 1 }
                    }
                    done.fulfill()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { service.releaseHeld() }
            wait(for: [done], timeout: 10)
            XCTAssertEqual(successes.current, 200)
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 6)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(client.admittedRequestBytes, 0)
        }
    }

    func testASecondClientWaitsItsTurnBehindASlowBatchWithoutLosingTheHelper() {
        let service = FakeImageDecodeService(workers: 2), workers = OperationQueue()
        workers.maxConcurrentOperationCount = 2
        service.onDecode = { _, request, reply in
            workers.addOperation { Thread.sleep(forTimeInterval: 1); reply(FakeImageDecodeService.onePixelReply(request)) }
        }
        withFakeClient(service) { client, service in
            let first = expectation(description: "18 slow decodes"), second = expectation(description: "the other client decodes")
            client.decodeBatch((0 ..< 18).map { (Data([UInt8($0)]), ImageDecodeOptions()) }) { XCTAssertEqual($0.compactMap { $0?.image }.count, 18); first.fulfill() }
            waitUntil { service.callCount == 2 }
            client.uncached().decodeWithRetryKeepingClient(Data([250])) { XCTAssertNotNil($0?.image); second.fulfill() }
            wait(for: [first, second], timeout: 20)
            XCTAssertEqual(service.connectionCount, 1)
        }
    }

    func testCancellingHeadAdmissionWaiterAdmitsSmallerWaiterBehindIt() {
        let heldFirstData = Data(repeating: 1, count: 35 << 20)
        let heldSecondData = Data(repeating: 2, count: 35 << 20)
        let blockerData = Data(repeating: 3, count: 59 << 20)
        let options = ImageDecodeOptions(maxPixelSize: 64, probeOnly: true)
        withFakeClient(FakeImageDecodeService(workers: 3, holding: true)) { client, service in
            client.payloadKeyForData = { UInt64($0.first ?? 0) }
            let heldFirstDone = expectation(description: "first held")
            let heldSecondDone = expectation(description: "second held")
            let blockerDone = expectation(description: "blocker cancelled")
            let smallDone = expectation(description: "small admitted")
            let heldFirst = client.decodeWithRetry(heldFirstData, options: options) {
                XCTAssertNotNil($0)
                heldFirstDone.fulfill()
            }
            let heldSecond = client.decodeWithRetry(heldSecondData, options: options) {
                XCTAssertNotNil($0)
                heldSecondDone.fulfill()
            }
            waitUntil(timeout: 5) { service.callCount == 2 }
            XCTAssertEqual(service.callCount, 2)
            let blocker = client.decodeWithRetry(blockerData, options: options) {
                XCTAssertNil($0)
                blockerDone.fulfill()
            }
            Thread.sleep(forTimeInterval: 0.1)
            let small = client.decodeWithRetry(Data([4]), options: options) {
                XCTAssertNotNil($0)
                smallDone.fulfill()
            }
            Thread.sleep(forTimeInterval: 0.1)
            XCTAssertEqual(client.admittedRequestCount, 2)
            XCTAssertEqual(service.callCount, 2)
            blocker.cancel()
            wait(for: [blockerDone], timeout: 5)
            waitUntil(timeout: 2) { service.callCount == 3 }
            XCTAssertEqual(service.callCount, 3)
            XCTAssertEqual(service.receivedInputs.last, 4)
            service.releaseHeld()
            wait(for: [heldFirstDone, heldSecondDone, smallDone], timeout: 5)
            XCTAssertEqual(client.admittedRequestCount, 0)
            XCTAssertEqual(client.admittedRequestBytes, 0)
            withExtendedLifetime((heldFirst, heldSecond, blocker, small)) {}
        }
    }
}

private extension ImageDecodeClient {
    func decodeWithRetryKeepingClient(_ data: Data, completion: @escaping (ImageDecodeResult?) -> Void) {
        decode(data) { result in withExtendedLifetime(self) { completion(result) } }
    }
}
