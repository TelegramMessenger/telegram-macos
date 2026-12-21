import XCTest
import AppKit
import Vision
@testable import DocumentServer
import DocumentXPC

@available(macOS 10.15, *)
private final class StaleBarcode: VNBarcodeObservation {
    override var payloadStringValue: String? { "previous-image" }
}

@available(macOS 10.15, *)
private final class FailingBarcodeHandler: VNImageRequestHandler {
    override func perform(_ requests: [VNRequest]) throws {
        if requests.contains(where: { $0 is VNDetectBarcodesRequest }) { throw NSError(domain: "QR", code: 1) }
        requests.forEach { $0.setValue([], forKey: "results") }
    }
}

@available(macOS 10.15, *)
final class DocumentRecognitionRuntimeTests: XCTestCase {
    func testRuntimeReuseProgressOwnershipFailureResetAndSessionIsolation() {
        final class Owner {}
        let runtime = DocumentRecognitionRuntime()
        let first = runtime.withRequests(progress: nil) { $0 }
        let second = runtime.withRequests(progress: nil) { $0 }
        XCTAssertTrue(first.text === second.text && first.qr === second.qr)
        XCTAssertTrue(second.text.usesLanguageCorrection && second.text.preferBackgroundProcessing)
        XCTAssertEqual(second.text.recognitionLevel, .accurate)
        XCTAssertEqual(second.qr.symbologies, [.qr])
        if #available(macOS 13.0, *) {
            XCTAssertEqual(second.text.revision, VNRecognizeTextRequestRevision3)
            XCTAssertTrue(second.text.automaticallyDetectsLanguage)
        }

        weak var weakOwner: Owner?
        autoreleasepool {
            let owner = Owner(); weakOwner = owner
            runtime.withRequests(progress: { _ in withExtendedLifetime(owner) {} }) { XCTAssertNotNil($0.text.value(forKey: "progressHandler")) }
        }
        XCTAssertNil(weakOwner)
        runtime.withRequests(progress: nil) { XCTAssertNil($0.text.value(forKey: "progressHandler")) }

        XCTAssertThrowsError(try runtime.withRequests(progress: { _ in }) { _ in throw NSError(domain: "recognition", code: 1) })
        XCTAssertNil(first.text.value(forKey: "progressHandler"))
        let next = runtime.withRequests(progress: nil) { $0 }
        XCTAssertFalse(first.text === next.text || first.qr === next.qr)

        let other = DocumentRecognitionRuntime()
        let b = other.withRequests(progress: nil) { $0 }
        XCTAssertFalse(next.text === b.text)
        next.text.cancel(); next.qr.cancel(); runtime.reset()
        XCTAssertFalse(next.text === runtime.withRequests(progress: nil) { $0.text })
        XCTAssertTrue(b.text === other.withRequests(progress: nil) { $0.text })
    }

    func testFailedQRHasNoStalePayloadAndPDFWarmupRunsSynthetically() throws {
        let runtime = DocumentRecognitionRuntime()
        runtime.withRequests(progress: nil) { $0.qr.setValue([StaleBarcode(boundingBox: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))], forKey: "results") }
        let image = try makeTestImage()
        for mode in [DocumentRecognitionMode.textAndQR, .text] {
            XCTAssertEqual(try DocumentParser.recognize(makeHandler: { FailingBarcodeHandler(cgImage: image) }, mode: mode, progress: nil, register: nil, runtime: runtime)?.map(\.text), [])
        }
        awaitCallback("failed QR background", timeout: 1) { done in
            DispatchQueue.global().async {
                XCTAssertEqual(try? DocumentParser.recognize(makeHandler: { FailingBarcodeHandler(cgImage: image) }, mode: .textAndQR, progress: nil, register: nil, runtime: runtime)?.map(\.text), [])
                done()
            }
        }
        awaitCallback("native synthetic PDF warmed", timeout: 3) { done in
            DispatchQueue.global().async { let warmup = DocumentServiceWarmup(); XCTAssertTrue(warmup.preparePDF()); XCTAssertTrue(warmup.preparePDF()); done() }
        }
    }
}
