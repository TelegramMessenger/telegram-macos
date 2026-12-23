import XCTest
import Vision
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentRecognitionProgressTransportTests: XCTestCase {
    @available(macOS 10.15, *)
    func testVisionProgressHandlerOnlyInstalledWhenSubscribed() {
        let runtime = DocumentRecognitionRuntime()
        let plain = runtime.withRequests(progress: nil) { $0 }
        XCTAssertNil(plain.text.value(forKey: "progressHandler"))
        XCTAssertTrue(plain.text.preferBackgroundProcessing && plain.text.usesLanguageCorrection)
        XCTAssertEqual(plain.text.recognitionLevel, .accurate)
        XCTAssertEqual(plain.qr.symbologies, [.qr])

        var fractions: [Double] = []
        runtime.withRequests(progress: { fractions.append($0) }) { subscribed in
            XCTAssertTrue(plain.text === subscribed.text)
            subscribed.text.progressHandler(subscribed.text, 0.5, nil)
            subscribed.text.progressHandler(subscribed.text, 1, nil)
            XCTAssertEqual(fractions, [0.5, 1])
            subscribed.text.cancel(); subscribed.qr.cancel()
            XCTAssertNotNil(subscribed.text.value(forKey: "progressHandler"))
        }
        XCTAssertNil(plain.text.value(forKey: "progressHandler"))
    }
}
