import XCTest
import Vision
import Darwin
@testable import DocumentXPC
@testable import DocumentServer

@available(macOS 10.15, *)
private final class RecordingRecognitionHandler: VNImageRequestHandler {
    var receive: (([VNRequest]) -> Void)?
    override func perform(_ requests: [VNRequest]) throws { receive?(requests) }
}

@available(macOS 10.15, *)
final class DocumentConcurrentRecognitionTests: XCTestCase {
    func testQRWorkerKeepsTheActivePayloadCrashMarker() {
        let completed = expectation(description: "QR failure remains attributed")
        DispatchQueue.global().async {
            let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
            marker.initialize(to: DocumentLimits.boardSlotIdle)
            defer { marker.deinitialize(count: 1); marker.deallocate() }
            let watchdog = DocumentWatchdog(limit: 2, terminate: { XCTFail("Unexpected timeout") })
            let requests = DocumentParser.recognitionRequests(progress: nil)
            watchdog.guarded(marker: marker) {
                do {
                    try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr, performQR: { _ in
                        DocumentCrashMarker.markCurrentAsCulprit()
                    }, perform: { _ in })
                } catch { XCTFail("\(error)") }
            }
            XCTAssertEqual(marker.pointee, DocumentLimits.boardSlotCulprit)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 3)
    }

    func testMainThreadNeverJoinsAnAdditionalRecognitionWorker() throws {
        XCTAssertTrue(Thread.isMainThread)
        let requests = DocumentParser.recognitionRequests(progress: nil)
        var calls = 0
        try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr, performQR: { _ in
            XCTFail("Main-thread caller would have to wait")
        }, perform: { batch in
            calls += 1
            XCTAssertEqual(batch.map(ObjectIdentifier.init), [requests.qr, requests.text].map(ObjectIdentifier.init))
        })
        XCTAssertEqual(calls, 1)
    }

    func testQRWorkerHasAnAlternateSignalStackBeforeFrameworkWork() {
        let completed = expectation(description: "QR stack is prepared")
        DispatchQueue.global().async {
            let requests = DocumentParser.recognitionRequests(progress: nil)
            do {
                try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr, performQR: { _ in
                    var stack = stack_t()
                    XCTAssertEqual(sigaltstack(nil, &stack), 0)
                    XCTAssertEqual(stack.ss_flags & SS_DISABLE, 0)
                    XCTAssertGreaterThanOrEqual(stack.ss_size, DocumentCrashMarker.alternateStackSize)
                }, perform: { _ in })
            } catch { XCTFail("\(error)") }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
    }

    func testIndependentHandlersOverlapQRAndTextWithoutCombiningRequests() {
        let completed = expectation(description: "both operations complete")
        DispatchQueue.global().async {
            let requests = DocumentParser.recognitionRequests(progress: nil)
            let qrStarted = DispatchSemaphore(value: 0)
            let textStarted = DispatchSemaphore(value: 0)
            do {
                try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr, performQR: { batch in
                    XCTAssertFalse(Thread.isMainThread)
                    XCTAssertEqual(batch.map(ObjectIdentifier.init), [ObjectIdentifier(requests.qr)])
                    qrStarted.signal()
                    XCTAssertEqual(textStarted.wait(timeout: .now() + 1), .success)
                }, perform: { batch in
                    XCTAssertFalse(Thread.isMainThread)
                    XCTAssertEqual(batch.map(ObjectIdentifier.init), [ObjectIdentifier(requests.text)])
                    textStarted.signal()
                    XCTAssertEqual(qrStarted.wait(timeout: .now() + 1), .success)
                })
            } catch { XCTFail("\(error)") }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 3)
    }

    func testTextFailureDoesNotReleaseRegistrationOrImageBeforeQRFinishes() {
        let textFailed = expectation(description: "text failure reached")
        let qrStarted = expectation(description: "QR still using image")
        let completed = DispatchSemaphore(value: 0)
        let releaseQR = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            let requests = DocumentParser.recognitionRequests(progress: nil)
            var textCalls = 0
            do {
                try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr, performQR: { _ in
                    qrStarted.fulfill()
                    XCTAssertEqual(releaseQR.wait(timeout: .now() + 2), .success)
                }, perform: { _ in
                    textCalls += 1
                    if textCalls == 1 { textFailed.fulfill() }
                    throw NSError(domain: "text", code: 17)
                })
                XCTFail("Text error was swallowed")
            } catch {
                XCTAssertEqual((error as NSError).code, 17)
            }
            completed.signal()
        }
        wait(for: [textFailed, qrStarted], timeout: 1)
        XCTAssertEqual(completed.wait(timeout: .now() + 0.05), .timedOut)
        releaseQR.signal()
        XCTAssertEqual(completed.wait(timeout: .now() + 1), .success)
    }

    func testIndependentQRFailureRetainsSuccessfulTextWithoutRetry() {
        let completed = expectation(description: "text survives QR framework failure")
        DispatchQueue.global().async {
            let requests = DocumentParser.recognitionRequests(progress: nil)
            var textCalls = 0
            let qrCalled = DispatchSemaphore(value: 0)
            do {
                try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr, performQR: { batch in
                    XCTAssertEqual(batch.map(ObjectIdentifier.init), [ObjectIdentifier(requests.qr)])
                    qrCalled.signal()
                    throw NSError(domain: "QR", code: 19)
                }, perform: { batch in
                    XCTAssertEqual(batch.map(ObjectIdentifier.init), [ObjectIdentifier(requests.text)])
                    textCalls += 1
                })
            } catch { XCTFail("\(error)") }
            XCTAssertEqual(qrCalled.wait(timeout: .now()), .success)
            XCTAssertEqual(textCalls, 1)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
    }

    func testProductionRecognitionCreatesDistinctHandlersAndRetainsRegistrationUntilBothFinish() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let completed = expectation(description: "independent handlers joined")
        DispatchQueue.global().async {
            let lock = NSLock()
            var handlers: [RecordingRecognitionHandler] = []
            var finished = 0
            var registered = 0
            do {
                _ = try DocumentParser.recognize(makeHandler: {
                    let handler = RecordingRecognitionHandler(cgImage: image)
                    handler.receive = { requests in
                        lock.lock()
                        defer { lock.unlock() }
                        XCTAssertEqual(registered, 2)
                        XCTAssertEqual(requests.count, 1)
                        finished += 1
                    }
                    lock.lock()
                    handlers.append(handler)
                    lock.unlock()
                    return handler
                }, mode: .textAndQR, progress: nil, register: { requests in
                    lock.lock()
                    defer { lock.unlock() }
                    registered = requests.count
                    if requests.isEmpty { XCTAssertEqual(finished, 2) }
                })
            } catch { XCTFail("\(error)") }
            XCTAssertEqual(handlers.count, 2)
            XCTAssertEqual(Set(handlers.map(ObjectIdentifier.init)).count, 2)
            XCTAssertEqual(registered, 0)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
    }

    func testSingleModesDoNotStartTheAdditionalHandler() throws {
        let requests = DocumentParser.recognitionRequests(progress: nil)
        for (mode, request) in [(DocumentRecognitionMode.text, requests.text as VNRequest), (.qr, requests.qr as VNRequest)] {
            var calls = 0
            try DocumentParser.performRecognitionRequests(mode: mode, text: requests.text, qr: requests.qr, performQR: { _ in
                XCTFail("Unused handler started")
            }, perform: { batch in
                calls += 1
                XCTAssertEqual(batch.map(ObjectIdentifier.init), [ObjectIdentifier(request)])
            })
            XCTAssertEqual(calls, 1)
        }
    }
}
