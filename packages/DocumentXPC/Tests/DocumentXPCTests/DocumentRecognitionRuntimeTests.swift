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
    func testSuccessfulRequestsReuseModelsWithUnchangedConfiguration() {
        let runtime = DocumentRecognitionRuntime()
        let first = runtime.withRequests(progress: nil) { $0 }
        let second = runtime.withRequests(progress: nil) { $0 }
        XCTAssertTrue(first.text === second.text)
        XCTAssertTrue(first.qr === second.qr)
        XCTAssertTrue(second.text.usesLanguageCorrection)
        XCTAssertTrue(second.text.preferBackgroundProcessing)
        XCTAssertEqual(second.text.recognitionLevel, .accurate)
        XCTAssertEqual(second.qr.symbologies, [.qr])
        if #available(macOS 13.0, *) {
            XCTAssertEqual(second.text.revision, VNRecognizeTextRequestRevision3)
            XCTAssertTrue(second.text.automaticallyDetectsLanguage)
        }
    }

    func testProgressOwnerReleasedBeforeNextRequest() {
        final class Owner {}
        let runtime = DocumentRecognitionRuntime()
        weak var weakOwner: Owner?
        autoreleasepool {
            let owner = Owner()
            weakOwner = owner
            runtime.withRequests(progress: { _ in withExtendedLifetime(owner) {} }) { requests in
                XCTAssertNotNil(requests.text.value(forKey: "progressHandler"))
            }
        }
        XCTAssertNil(weakOwner)
        runtime.withRequests(progress: nil) { requests in
            XCTAssertNil(requests.text.value(forKey: "progressHandler"))
        }
    }

    func testFailedFrameworkWorkDropsRequestsAndProgress() {
        let runtime = DocumentRecognitionRuntime()
        let first = runtime.withRequests(progress: nil) { $0 }
        XCTAssertThrowsError(try runtime.withRequests(progress: { _ in }) { _ in
            throw NSError(domain: "recognition", code: 1)
        })
        XCTAssertNil(first.text.value(forKey: "progressHandler"))
        let next = runtime.withRequests(progress: nil) { $0 }
        XCTAssertFalse(first.text === next.text)
        XCTAssertFalse(first.qr === next.qr)
    }

    func testCancelledSessionCanDiscardModelsWithoutAffectingAnotherSession() {
        let first = DocumentRecognitionRuntime(), second = DocumentRecognitionRuntime()
        let a = first.withRequests(progress: nil) { $0 }
        let b = second.withRequests(progress: nil) { $0 }
        XCTAssertFalse(a.text === b.text)
        a.text.cancel()
        a.qr.cancel()
        first.reset()
        let next = first.withRequests(progress: nil) { $0 }
        XCTAssertFalse(a.text === next.text)
        XCTAssertTrue(b.text === second.withRequests(progress: nil) { $0.text })
    }

    func testFailedQRDoesNotReturnPreviousImageObservationsFromReusedRequest() throws {
        let runtime = DocumentRecognitionRuntime()
        runtime.withRequests(progress: nil) { requests in
            requests.qr.setValue([StaleBarcode(boundingBox: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5))], forKey: "results")
        }
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        for mode in [DocumentRecognitionMode.textAndQR, .text] {
            let result = try DocumentParser.recognize(makeHandler: { FailingBarcodeHandler(cgImage: image) }, mode: mode, progress: nil, register: nil, runtime: runtime)
            XCTAssertEqual(result?.map(\.text), [])
        }
        let completed = expectation(description: "failed QR has no stale payload")
        DispatchQueue.global().async {
            do {
                let result = try DocumentParser.recognize(makeHandler: { FailingBarcodeHandler(cgImage: image) }, mode: .textAndQR, progress: nil, register: nil, runtime: runtime)
                XCTAssertEqual(result?.map(\.text), [])
            } catch { XCTFail("Text should still succeed: \(error)") }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
    }

    func testSyntheticPDFWarmupUsesNativeRasterWithoutReceivedInput() {
        let completed = expectation(description: "native synthetic PDF warmed")
        DispatchQueue.global().async {
            let warmup = DocumentServiceWarmup()
            XCTAssertTrue(warmup.preparePDF())
            XCTAssertTrue(warmup.preparePDF())
            completed.fulfill()
        }
        wait(for: [completed], timeout: 3)
    }
}
