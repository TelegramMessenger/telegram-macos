import XCTest
import Vision
@testable import DocumentXPC
@testable import DocumentServer

@available(macOS 10.15, *)
final class DocumentVisionSchedulingTests: XCTestCase {
    func testAutomaticTextAndQRShareOneVisionSchedulingPass() throws {
        let requests = DocumentParser.recognitionRequests(progress: nil)
        var batches: [[VNRequest]] = []
        try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr) { batches.append($0) }
        XCTAssertEqual(batches.count, 1)
        XCTAssertEqual(batches.first?.map(ObjectIdentifier.init), [requests.qr, requests.text].map(ObjectIdentifier.init))
    }

    func testSingleRecognitionModesScheduleOnlyTheirRequestedOperation() throws {
        let requests = DocumentParser.recognitionRequests(progress: nil)
        for (mode, expected) in [(DocumentRecognitionMode.text, requests.text as VNRequest), (.qr, requests.qr as VNRequest)] {
            var batches: [[VNRequest]] = []
            try DocumentParser.performRecognitionRequests(mode: mode, text: requests.text, qr: requests.qr) { batches.append($0) }
            XCTAssertEqual(batches.count, 1)
            XCTAssertEqual(batches.first?.map(ObjectIdentifier.init), [ObjectIdentifier(expected)])
        }
    }
    func testBatchFailureRetainsBetaIndependentQRFailureAndSuccessfulText() throws {
        let requests = DocumentParser.recognitionRequests(progress: nil)
        var batches: [[VNRequest]] = []
        try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr) { batch in
            batches.append(batch)
            if batch.contains(where: { $0 === requests.qr }) { throw NSError(domain: "Vision", code: 1) }
        }
        XCTAssertEqual(batches.map { $0.map(ObjectIdentifier.init) }, [[requests.qr, requests.text], [requests.qr], [requests.text]].map { $0.map(ObjectIdentifier.init) })
    }

    func testSingleQRFrameworkFailureRemainsTransient() {
        let requests = DocumentParser.recognitionRequests(progress: nil)
        XCTAssertThrowsError(try DocumentParser.performRecognitionRequests(mode: .qr, text: requests.text, qr: requests.qr) { _ in
            throw NSError(domain: "Vision", code: 1)
        })
    }

    func testTextFrameworkFailureIsPropagatedAfterBatchFallback() {
        let requests = DocumentParser.recognitionRequests(progress: nil)
        var batches: [[VNRequest]] = []
        XCTAssertThrowsError(try DocumentParser.performRecognitionRequests(mode: .textAndQR, text: requests.text, qr: requests.qr) { batch in
            batches.append(batch)
            if batch.contains(where: { $0 === requests.text }) { throw NSError(domain: "Vision", code: 2) }
        })
        XCTAssertEqual(batches.map { $0.count }, [2, 1, 1])
    }

}
