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
    private func onBackground(_ body: @escaping () throws -> Void) {
        awaitCallback("background recognition", timeout: 3) { done in
            DispatchQueue.global().async {
                do { try body() } catch { XCTFail("\(error)") }
                done()
            }
        }
    }

    func testQRWorkerKeepsCrashMarkerAlternateStackAndOverlapsText() {
        onBackground {
            let marker = DocumentMarker(DocumentLimits.makeBoard()!)!
            marker.value = DocumentLimits.boardSlotIdle
            let watchdog = DocumentWatchdog(limit: 2, terminate: { XCTFail("Unexpected timeout") })
            let requests = DocumentParser.recognitionRequests(progress: nil)
            var guardError: Error?
            watchdog.guarded(marker: marker) {
                do {
                    try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr, performQR: { _ in
                        var stack = stack_t()
                        XCTAssertEqual(sigaltstack(nil, &stack), 0)
                        XCTAssertEqual(stack.ss_flags & SS_DISABLE, 0)
                        XCTAssertGreaterThanOrEqual(stack.ss_size, DocumentCrashMarker.alternateStackSize)
                        DocumentCrashMarker.markCurrentAsCulprit()
                    }, perform: { _ in })
                } catch { guardError = error }
            }
            if let guardError { throw guardError }
            XCTAssertEqual(marker.value, DocumentLimits.boardSlotCulprit)

            let qrStarted = DispatchSemaphore(value: 0), textStarted = DispatchSemaphore(value: 0)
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
        }
    }

    func testTextFailureWaitsForQRAndIndependentQRFailureRetainsText() {
        let textFailed = expectation(description: "text failure"), qrStarted = expectation(description: "QR using image")
        let completed = DispatchSemaphore(value: 0), releaseQR = DispatchSemaphore(value: 0)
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
            } catch { XCTAssertEqual((error as NSError).code, 17) }
            completed.signal()
        }
        wait(for: [textFailed, qrStarted], timeout: 1)
        XCTAssertEqual(completed.wait(timeout: .now() + 0.05), .timedOut)
        releaseQR.signal()
        XCTAssertEqual(completed.wait(timeout: .now() + 1), .success)

        onBackground {
            let requests = DocumentParser.recognitionRequests(progress: nil)
            var textCalls = 0
            let qrCalled = DispatchSemaphore(value: 0)
            try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr, performQR: { batch in
                XCTAssertEqual(batch.map(ObjectIdentifier.init), [ObjectIdentifier(requests.qr)])
                qrCalled.signal()
                throw NSError(domain: "QR", code: 19)
            }, perform: { batch in
                XCTAssertEqual(batch.map(ObjectIdentifier.init), [ObjectIdentifier(requests.text)])
                textCalls += 1
            })
            XCTAssertEqual(qrCalled.wait(timeout: .now()), .success)
            XCTAssertEqual(textCalls, 1)
        }
    }

    func testProductionHandlersSingleModesMainThreadAndBatchScheduling() throws {
        XCTAssertTrue(Thread.isMainThread)
        let requests = DocumentParser.recognitionRequests(progress: nil)
        var mainCalls = 0
        try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr, performQR: { _ in XCTFail("Main thread spawned worker") }, perform: { batch in
            mainCalls += 1
            XCTAssertEqual(batch.map(ObjectIdentifier.init), [requests.qr, requests.text].map(ObjectIdentifier.init))
        })
        XCTAssertEqual(mainCalls, 1)

        let image = try makeTestImage()
        onBackground {
            let lock = NSLock()
            var handlers: [RecordingRecognitionHandler] = [], finished = 0, registered = 0
            _ = try DocumentParser.recognize(makeHandler: {
                let handler = RecordingRecognitionHandler(cgImage: image)
                handler.receive = { batch in lock.lock(); defer { lock.unlock() }; XCTAssertEqual(registered, 2); XCTAssertEqual(batch.count, 1); finished += 1 }
                lock.lock(); handlers.append(handler); lock.unlock()
                return handler
            }, mode: .textAndQR, progress: nil, register: { batch in
                lock.lock(); defer { lock.unlock() }; registered = batch.count; if batch.isEmpty { XCTAssertEqual(finished, 2) }
            })
            XCTAssertEqual(Set(handlers.map(ObjectIdentifier.init)).count, 2)
            XCTAssertEqual(registered, 0)
        }

        for (mode, request) in [(DocumentRecognitionMode.text, requests.text as VNRequest), (.qr, requests.qr as VNRequest)] {
            var batches: [[VNRequest]] = []
            try DocumentParser.performRecognitionRequests(mode: mode, text: requests.text, qr: requests.qr, performQR: { _ in XCTFail() }, perform: { batches.append($0) })
            XCTAssertEqual(batches.map { $0.map(ObjectIdentifier.init) }, [[ObjectIdentifier(request)]])
            var scheduled: [[VNRequest]] = []
            try DocumentParser.performRecognitionRequests(mode: mode, text: requests.text, qr: requests.qr) { scheduled.append($0) }
            XCTAssertEqual(scheduled.map { $0.map(ObjectIdentifier.init) }, [[ObjectIdentifier(request)]])
        }
        var combined: [[VNRequest]] = []
        try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr) { combined.append($0) }
        XCTAssertEqual(combined.map { $0.map(ObjectIdentifier.init) }, [[requests.qr, requests.text].map(ObjectIdentifier.init)])
        var qrFallback: [[VNRequest]] = []
        try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr) { batch in
            qrFallback.append(batch)
            if batch.contains(where: { $0 === requests.qr }) { throw NSError(domain: "Vision", code: 1) }
        }
        XCTAssertEqual(qrFallback.map { $0.map(ObjectIdentifier.init) }, [[requests.qr, requests.text], [requests.qr], [requests.text]].map { $0.map(ObjectIdentifier.init) })
        XCTAssertThrowsError(try DocumentParser.performRecognitionRequests(mode: .qr, text: requests.text, qr: requests.qr) { _ in throw NSError(domain: "Vision", code: 1) })
        var textFail: [[VNRequest]] = []
        XCTAssertThrowsError(try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr) { batch in
            textFail.append(batch)
            if batch.contains(where: { $0 === requests.text }) { throw NSError(domain: "Vision", code: 2) }
        })
        XCTAssertEqual(textFail.map(\.count), [2, 1, 1])
    }
}
