import XCTest
import AppKit
import DocumentXPC
import SwiftSignalKit
@testable import RecognitionHarness

final class RecognitionTests: XCTestCase {
    override func setUp() {
        TextRecognizing.documentClient = RecognitionHarness.DocumentClient()
        _ = TextRecognizing.Cache.cached.swap(nil)
        _ = TextRecognizing.Cache.writes.swap(0)
        _ = TextRecognizing.Cache.deferWrites.swap(false)
        _ = TextRecognizing.Cache.pendingWrites.swap([])
        _ = Translate.beforeDetection.swap(nil)
    }

    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    private func observations() -> [DocumentRecognition] {
        [
            .init(kind: .text, text: "bonjour", topLeft: CGPoint(x: 0.125, y: 0.875), topRight: CGPoint(x: 0.75, y: 0.875), bottomLeft: CGPoint(x: 0.125, y: 0.5), bottomRight: CGPoint(x: 0.75, y: 0.5), boundingBox: CGRect(x: 0.125, y: 0.5, width: 0.625, height: 0.375)),
            .init(kind: .qr, text: "https://telegram.org", topLeft: CGPoint(x: 0.25, y: 0.75), topRight: CGPoint(x: 0.5, y: 0.75), bottomLeft: CGPoint(x: 0.25, y: 0.25), bottomRight: CGPoint(x: 0.5, y: 0.25), boundingBox: CGRect(x: 0.25, y: 0.25, width: 0.25, height: 0.5))
        ]
    }

    func testMapsTextQRGeometryLanguageProgressAndCachesSuccess() throws {
        let source = try image()
        let done = expectation(description: "recognized")
        let values = Atomic<[TextRecognizing.Result]>(value: [])
        let data = observations()
        TextRecognizing.documentClient.onRequest = { pending in
            XCTAssertEqual(pending.mode.rawValue, DocumentRecognitionMode.textAndQR.rawValue)
            pending.progress(0.375)
            pending.completion(data)
        }
        let disposable = TextRecognizing.recognize(source, postbox: Postbox(), stableId: MediaId(id: 1)).start(next: { value in
            _ = values.modify { $0 + [value] }
        }, completed: { done.fulfill() })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 5)
        let received = values.with { $0 }
        XCTAssertEqual(received.count, 2)
        guard received.count == 2, case let .progress(progress) = received[0], case let .finish(resultImage, texts, barcodes) = received[1] else { return XCTFail("expected progress and finish") }
        XCTAssertEqual(progress, 0.375)
        XCTAssertTrue(resultImage === source)
        XCTAssertEqual(texts.count, 1)
        XCTAssertEqual(texts.first?.text, "bonjour")
        XCTAssertEqual(texts.first?.language, "fr")
        XCTAssertEqual(texts.first?.topLeft, data[0].topLeft)
        XCTAssertEqual(texts.first?.topRight, data[0].topRight)
        XCTAssertEqual(texts.first?.bottomLeft, data[0].bottomLeft)
        XCTAssertEqual(texts.first?.bottomRight, data[0].bottomRight)
        XCTAssertEqual(texts.first?.boundingBox, data[0].boundingBox)
        XCTAssertEqual(barcodes.count, 1)
        XCTAssertEqual(barcodes.first?.payload, data[1].text)
        XCTAssertEqual(barcodes.first?.topLeft, data[1].topLeft)
        XCTAssertEqual(barcodes.first?.topRight, data[1].topRight)
        XCTAssertEqual(barcodes.first?.bottomLeft, data[1].bottomLeft)
        XCTAssertEqual(barcodes.first?.bottomRight, data[1].bottomRight)
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 1)
    }

    func testCacheHitBypassesDocumentService() throws {
        _ = TextRecognizing.Cache.cached.swap(.init(texts: [], barcodes: []))
        let done = expectation(description: "cached")
        let disposable = TextRecognizing.recognize(try image(), postbox: Postbox(), stableId: MediaId(id: 2)).start(completed: { done.fulfill() })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(TextRecognizing.documentClient.count.with { $0 }, 0)
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 0)
    }

    func testLegacyCacheWithoutBarcodesRunsService() throws {
        _ = TextRecognizing.Cache.cached.swap(.init(texts: [], barcodes: nil))
        TextRecognizing.documentClient.onRequest = { $0.completion([]) }
        let done = expectation(description: "updated")
        let disposable = TextRecognizing.recognize(try image(), postbox: Postbox(), stableId: MediaId(id: 3)).start(completed: { done.fulfill() })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(TextRecognizing.documentClient.count.with { $0 }, 1)
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 1)
    }

    func testServiceFailureProducesUncachedPlaceholderAndNextRequestRecovers() throws {
        let source = try image()
        TextRecognizing.documentClient.onRequest = { $0.completion(nil) }
        let failed = expectation(description: "placeholder")
        let firstValues = Atomic<[TextRecognizing.Result]>(value: [])
        let first = TextRecognizing.recognize(source, postbox: Postbox(), stableId: MediaId(id: 4)).start(next: { value in
            _ = firstValues.modify { $0 + [value] }
        }, completed: { failed.fulfill() })
        wait(for: [failed], timeout: 5)
        first.dispose()
        guard case let .finish(resultImage, texts, barcodes)? = firstValues.with({ $0.last }) else { return XCTFail("missing placeholder") }
        XCTAssertTrue(resultImage === source)
        XCTAssertTrue(texts.isEmpty)
        XCTAssertTrue(barcodes.isEmpty)
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 0)
        let healthy = expectation(description: "healthy")
        let data = observations()
        TextRecognizing.documentClient.onRequest = { $0.completion(data) }
        let second = TextRecognizing.recognize(source, postbox: Postbox(), stableId: MediaId(id: 5)).start(completed: { healthy.fulfill() })
        defer { second.dispose() }
        wait(for: [healthy], timeout: 5)
        XCTAssertEqual(TextRecognizing.documentClient.count.with { $0 }, 2)
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 1)
    }

    func testExplicitRecognitionReportsAnUnavailableService() throws {
        let source = try image()
        TextRecognizing.documentClient.onRequest = { $0.completion(nil) }
        let failed = expectation(description: "error")
        let values = Atomic(value: 0)
        let disposable = TextRecognizing.recognize(source, postbox: Postbox(), stableId: MediaId(id: 9), failsWhenUnavailable: true).start(next: { _ in
            _ = values.modify { $0 + 1 }
        }, error: { error in
            XCTAssertEqual(error, .generic)
            failed.fulfill()
        }, completed: { XCTFail("completed instead of failing") })
        defer { disposable.dispose() }
        wait(for: [failed], timeout: 5)
        XCTAssertEqual(values.with { $0 }, 0)
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 0)
    }

    func testCancellationStopsTransportAndSuppressesLateProgressResultAndCache() throws {
        let entered = expectation(description: "request started")
        let pending = Atomic<RecognitionHarness.DocumentClient.Pending?>(value: nil)
        let received = Atomic(value: 0)
        TextRecognizing.documentClient.onRequest = { request in
            _ = pending.swap(request)
            entered.fulfill()
        }
        let disposable = TextRecognizing.recognize(try image(), postbox: Postbox(), stableId: MediaId(id: 6)).start(next: { _ in
            _ = received.modify { $0 + 1 }
        })
        wait(for: [entered], timeout: 5)
        disposable.dispose()
        let request = try XCTUnwrap(pending.with { $0 })
        request.progress(0.5)
        request.completion(observations())
        let drained = expectation(description: "recognition queue drained")
        let probe = TextRecognizing.recognize(try image(), postbox: nil, stableId: nil)
        _ = TextRecognizing.Cache.cached.swap(.init(texts: [], barcodes: []))
        let probeDisposable = probe.start(completed: { drained.fulfill() })
        defer { probeDisposable.dispose() }
        wait(for: [drained], timeout: 5)
        XCTAssertTrue(request.request.cancelled.with { $0 })
        XCTAssertEqual(received.with { $0 }, 0)
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 0)
    }

    func testNoPostboxDoesNotCacheSuccessfulRecognition() throws {
        TextRecognizing.documentClient.onRequest = { $0.completion([]) }
        let done = expectation(description: "uncached success")
        let disposable = TextRecognizing.recognize(try image(), postbox: nil, stableId: nil).start(completed: { done.fulfill() })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 0)
    }

    func testCancellationDuringLanguageMappingDoesNotWriteCache() throws {
        let mapping = expectation(description: "mapping began")
        let resume = DispatchSemaphore(value: 0)
        _ = Translate.beforeDetection.swap {
            mapping.fulfill()
            XCTAssertEqual(resume.wait(timeout: .now() + 5), .success)
        }
        let data = observations()
        TextRecognizing.documentClient.onRequest = { $0.completion(data) }
        let disposable = TextRecognizing.recognize(try image(), postbox: Postbox(), stableId: MediaId(id: 7)).start(next: { _ in XCTFail("cancelled result") })
        wait(for: [mapping], timeout: 5)
        disposable.dispose()
        resume.signal()
        let drained = expectation(description: "mapping finished")
        _ = TextRecognizing.Cache.cached.swap(.init(texts: [], barcodes: []))
        let probe = TextRecognizing.recognize(try image(), postbox: nil, stableId: nil).start(completed: { drained.fulfill() })
        defer { probe.dispose() }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 0)
    }

    func testAcceptedResultCachesAfterSubscriberCompletes() throws {
        _ = TextRecognizing.Cache.deferWrites.swap(true)
        TextRecognizing.documentClient.onRequest = { $0.completion([]) }
        let done = expectation(description: "recognition completed")
        let disposable = TextRecognizing.recognize(try image(), postbox: Postbox(), stableId: MediaId(id: 8)).start(completed: { done.fulfill() })
        wait(for: [done], timeout: 5)
        disposable.dispose()
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 0)
        let writes = TextRecognizing.Cache.pendingWrites.swap([])
        XCTAssertEqual(writes.count, 1)
        writes.forEach { $0() }
        XCTAssertEqual(TextRecognizing.Cache.writes.with { $0 }, 1)
        XCTAssertNotNil(TextRecognizing.Cache.cached.with { $0 })
    }
}
