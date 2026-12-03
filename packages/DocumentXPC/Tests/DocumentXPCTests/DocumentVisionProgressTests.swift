import XCTest
import Vision
@testable import DocumentXPC
@testable import DocumentServer

@available(macOS 10.15, *)
final class DocumentVisionProgressTests: XCTestCase {
    func testRecognitionWithoutSubscriberDoesNotInstallProgressHandler() {
        let requests = DocumentParser.recognitionRequests(progress: nil)
        XCTAssertNil(requests.text.value(forKey: "progressHandler"))
        XCTAssertTrue(requests.text.preferBackgroundProcessing)
        XCTAssertTrue(requests.text.usesLanguageCorrection)
        XCTAssertEqual(requests.text.recognitionLevel, .accurate)
        XCTAssertEqual(requests.qr.symbologies, [.qr])
    }

    func testRecognitionSubscriberRetainsProgressAndCancellation() {
        var fractions: [Double] = []
        let requests = DocumentParser.recognitionRequests { fractions.append($0) }
        requests.text.progressHandler(requests.text, 0.5, nil)
        requests.text.progressHandler(requests.text, 1, nil)
        XCTAssertEqual(fractions, [0.5, 1])
        requests.text.cancel()
        requests.qr.cancel()
        XCTAssertNotNil(requests.text.value(forKey: "progressHandler"))
    }
}
