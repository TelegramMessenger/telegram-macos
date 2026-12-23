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
}

private extension ImageDecodeClient {
    func decodeWithRetryKeepingClient(_ data: Data, completion: @escaping (ImageDecodeResult?) -> Void) {
        decode(data) { result in withExtendedLifetime(self) { completion(result) } }
    }
}
