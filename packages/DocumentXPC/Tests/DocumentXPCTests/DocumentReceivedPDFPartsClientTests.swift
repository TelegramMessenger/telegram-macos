import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC

private final class ReceivedPDFPartsService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: ReceivedPDFPartsService
        init(_ service: ReceivedPDFPartsService) { self.service = service; super.init() }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }
    var offersParts = true
    var offersSurface = false
    var offersMapped = false
    var offersBuffers = false
    var bufferPreparations = 0
    var outputBuffers: [IOSurface]?
    var bufferResponse: (Data?, Int32, NSData?) = (nil, -1, nil)
    var bufferCalls = 0
    var acknowledgements: [Int64] = []
    var bufferPreparationReply: (([IOSurface]?) -> Void)?
    @objc func prepareReceivedPDFBuffers(reply: @escaping ([IOSurface]?) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        bufferPreparations += 1
        if let outputBuffers { reply(outputBuffers) } else { bufferPreparationReply = reply }
    }
    @objc func renderReceivedPDFBuffer(_ data: Data, request: Int64, reply: @escaping (Data?, Int32, NSData?) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        bufferCalls += 1
        reply(bufferResponse.0, bufferResponse.1, bufferResponse.2)
    }
    @objc func acknowledgeReceivedPDFSurface(_ request: Int64) {
        acknowledgements.append(request)
    }
    var mappedCalls = 0
    @objc func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) { reply(true) }
    var surfaceCalls = 0
    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(DocumentServiceXPC.prepareReceivedPDFBuffers(reply:)) { return offersBuffers }
        if aSelector == #selector(DocumentServiceXPC.renderReceivedPDFBuffer(_:request:reply:)) { return offersBuffers }
        if aSelector == NSSelectorFromString("renderReceivedPDFMappedPreview:request:reply:") { return offersMapped }
        if aSelector == #selector(DocumentServiceXPC.renderReceivedPDFPreview(_:request:reply:)) { return offersParts }
        if aSelector == #selector(DocumentServiceXPC.renderReceivedPDFSurface(_:request:reply:)) { return offersSurface }
        return super.responds(to: aSelector)
    }
    @objc func renderReceivedPDFMappedPreview(_ data: Data, request: Int64, reply: @escaping (Data?, NSData?) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        mappedCalls += 1
        reply(parts?.metadata, parts?.pixels)
    }
    @objc func renderReceivedPDFSurface(_ data: Data, request: Int64, reply: @escaping (Data?, IOSurface?) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        surfaceCalls += 1
        reply(nil, nil)
    }
    var parts: (metadata: Data, pixels: NSData)?
    var calls = 0
    var legacyCalls = 0
    var legacyReply: Data?
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { legacyCalls += 1; reply(legacyReply) }
    @objc func renderReceivedPDFPreview(_ data: Data, request: Int64, reply: @escaping (Data?, NSData?) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        calls += 1
        reply(parts?.metadata, parts?.pixels)
    }
}

final class DocumentReceivedPDFPartsClientTests: XCTestCase {
    func testPrewarmedBufferRouteValidatesSlotsAndKeepsMalformedRepliesTerminal() throws {
        guard let first = DocumentReceivedPDFWire.makeBuffer(), let second = DocumentReceivedPDFWire.makeBuffer() else { throw XCTSkip("IOSurface unavailable") }
        let service = ReceivedPDFPartsService()
        service.offersBuffers = true
        service.offersMapped = true
        service.outputBuffers = [first, second]
        let parts = try parts()
        memcpy(first.baseAddress, parts.pixels.bytes, parts.pixels.length)
        let metadata = try XCTUnwrap(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: first.allocationSize))
        service.bufferResponse = (metadata, 0, nil)
        let client = try client(service)
        let ready = expectation(description: "prewarmed buffers")
        client.prewarm { XCTAssertTrue($0); ready.fulfill() }
        wait(for: [ready], timeout: 2)
        let rendered = expectation(description: "shared buffer image")
        client.renderReceivedPDFPreview(data: Data("%PDF-healthy".utf8)) { page in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(page?.image.width, 8)
            XCTAssertEqual(page?.image.dataProvider?.data as Data?, parts.pixels as Data)
            rendered.fulfill()
        }
        wait(for: [rendered], timeout: 2)
        XCTAssertEqual(service.acknowledgements, [1])
        service.bufferResponse = (metadata, 2, nil)
        for _ in 0 ..< 2 {
            let rejected = expectation(description: "invalid slot is terminal")
            client.renderReceivedPDFPreview(data: Data("%PDF-invalid-slot".utf8)) { XCTAssertNil($0); rejected.fulfill() }
            wait(for: [rejected], timeout: 2)
        }
        XCTAssertEqual(service.bufferCalls, 2)
        service.bufferResponse = (metadata, 0, nil)
        let recovered = expectation(description: "unrelated PDF still renders")
        client.renderReceivedPDFPreview(data: Data("%PDF-other".utf8)) { XCTAssertNotNil($0); recovered.fulfill() }
        wait(for: [recovered], timeout: 2)
        XCTAssertEqual(service.bufferCalls, 3)
        XCTAssertEqual(service.mappedCalls, 0)
    }

    func testRecognitionLaneDoesNotAllocatePDFOutputBuffers() throws {
        let pdf = ReceivedPDFPartsService()
        let recognition = ReceivedPDFPartsService()
        recognition.offersBuffers = true
        let client = DocumentClient(recognitionConnection: { ReceivedPDFPartsService.Connection(recognition) }) { ReceivedPDFPartsService.Connection(pdf) }
        #if DEBUG
        client.requiresBoard = false
        #else
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface unavailable")
        #endif
        let ready = expectation(description: "independent recognition prewarm")
        client.prewarm { XCTAssertTrue($0); ready.fulfill() }
        wait(for: [ready], timeout: 2)
        XCTAssertEqual(recognition.bufferPreparations, 0)
    }

    func testPDFPrewarmWaitsForBufferPreparationAndMappingFailureKeepsMappedFallback() throws {
        let service = ReceivedPDFPartsService()
        service.offersBuffers = true
        service.offersMapped = true
        service.parts = try parts()
        let client = try client(service)
        let ready = expectation(description: "prewarm and buffer preparation")
        client.prewarm { success in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertTrue(success)
            XCTAssertEqual(service.bufferPreparations, 1)
            ready.fulfill()
        }
        let preparation = expectation(description: "buffer preparation requested")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(service.bufferPreparations, 1)
            service.bufferPreparationReply?(nil)
            preparation.fulfill()
        }
        wait(for: [preparation, ready], timeout: 2)
        let completed = expectation(description: "allocation failure is transient")
        client.renderReceivedPDFPreview(data: Data("%PDF-preview".utf8)) { page in
            XCTAssertNotNil(page)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(service.mappedCalls, 1)
    }

    func testPrewarmedPDFPrefersMappedSnapshotWithoutSurfaceAllocation() throws {
        let service = ReceivedPDFPartsService()
        service.offersMapped = true
        service.offersSurface = true
        service.parts = try parts()
        let client = try client(service)
        let ready = expectation(description: "prewarm")
        client.prewarm { success in XCTAssertTrue(success); ready.fulfill() }
        wait(for: [ready], timeout: 1)
        let completed = expectation(description: "mapped dispatch")
        client.renderReceivedPDFPreview(data: Data("%PDF-preview".utf8)) { page in
            XCTAssertNotNil(page)
            XCTAssertFalse(Thread.isMainThread)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        XCTAssertEqual(service.mappedCalls, 1)
        XCTAssertEqual(service.surfaceCalls, 0)
        XCTAssertEqual(service.calls, 0)
    }

    private func client(_ service: ReceivedPDFPartsService) throws -> DocumentClient {
        let client = DocumentClient { ReceivedPDFPartsService.Connection(service) }
        #if DEBUG
        client.requiresBoard = false
        #else
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface unavailable")
        #endif
        return client
    }

    func testPrewarmedPDFPrefersSharedSurfaceOverRasterSerialization() throws {
        let service = ReceivedPDFPartsService()
        service.offersSurface = true
        let client = try client(service)
        let ready = expectation(description: "prewarm")
        client.prewarm { success in XCTAssertTrue(success); ready.fulfill() }
        wait(for: [ready], timeout: 1)
        let completed = expectation(description: "surface dispatch")
        client.renderReceivedPDFPreview(data: Data("%PDF-preview".utf8)) { _ in completed.fulfill() }
        wait(for: [completed], timeout: 1)
        XCTAssertEqual(service.surfaceCalls, 1)
        XCTAssertEqual(service.calls, 0)
        XCTAssertEqual(service.legacyCalls, 0)
    }

    func testPrewarmedOlderHelperKeepsPartsCompatibility() throws {
        let service = ReceivedPDFPartsService()
        service.parts = try parts()
        let client = try client(service)
        let ready = expectation(description: "prewarm")
        client.prewarm { success in XCTAssertTrue(success); ready.fulfill() }
        wait(for: [ready], timeout: 1)
        let completed = expectation(description: "parts fallback")
        client.renderReceivedPDFPreview(data: Data("%PDF-preview".utf8)) { page in
            XCTAssertNotNil(page)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(service.surfaceCalls, 0)
    }

    private func parts() throws -> (metadata: Data, pixels: NSData) {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 8, height: 8)), image: XCTUnwrap(context.makeImage())))
    }

    func testReceivedPreviewPrefersImmutableNativePixelsWithoutSurfaceCopy() throws {
        let service = ReceivedPDFPartsService()
        service.offersSurface = true
        service.parts = try parts()
        let client = try client(service)
        let completed = expectation(description: "immutable native raster delivered")
        client.renderReceivedPDFPreview(data: Data("%PDF-received-surface".utf8)) { value in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(value?.image.width, 8)
            XCTAssertEqual(value?.image.height, 8)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(service.surfaceCalls, 0)
        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(service.legacyCalls, 0)
    }

    func testSurfaceOnlyHelpersRetainTheirCompatibilityRoute() throws {
        let service = ReceivedPDFPartsService()
        service.offersParts = false
        service.offersSurface = true
        let client = try client(service)
        let completed = expectation(description: "surface compatibility reply delivered")
        client.renderReceivedPDFPreview(data: Data("%PDF-older-surface-helper".utf8)) { value in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertNil(value)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(service.surfaceCalls, 1)
        XCTAssertEqual(service.calls, 0)
        XCTAssertEqual(service.legacyCalls, 0)
    }

    func testReceivedPreviewUsesSplitReplyWithoutLegacyRasterFrame() throws {
        let service = ReceivedPDFPartsService()
        service.parts = try parts()
        let client = try client(service)
        let completed = expectation(description: "native raster delivered")
        client.renderReceivedPDFPreview(data: Data("%PDF-received".utf8)) { value in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(value?.image.width, 8)
            XCTAssertEqual(value?.image.height, 8)
            XCTAssertEqual(value?.imageSize, CGSize(width: 8, height: 8))
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(service.legacyCalls, 0)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testMalformedSplitReplyIsTerminalAndUnrelatedPDFRecovers() throws {
        for missingMetadata in [false, true] {
            let service = ReceivedPDFPartsService()
            let valid = try parts()
            service.parts = missingMetadata ? (Data(), valid.pixels) : (valid.metadata, Data((valid.pixels as Data).dropLast()) as NSData)
            let client = try client(service)
            for _ in 0 ..< 2 {
                let rejected = expectation(description: "malformed split is terminal")
                client.renderReceivedPDFPreview(data: Data("%PDF-invalid-split".utf8)) { value in XCTAssertNil(value); rejected.fulfill() }
                wait(for: [rejected], timeout: 2)
            }
            XCTAssertEqual(service.calls, 1)
            service.parts = valid
            let recovered = expectation(description: "different PDF recovers")
            client.renderReceivedPDFPreview(data: Data("%PDF-valid-split".utf8)) { value in XCTAssertNotNil(value); recovered.fulfill() }
            wait(for: [recovered], timeout: 2)
            XCTAssertEqual(service.calls, 2)
        }
    }

    func testDirectNativeAPIRetainsItsSingleFrameReply() throws {
        let service = ReceivedPDFPartsService()
        service.parts = try parts()
        let valid = try XCTUnwrap(service.parts)
        service.legacyReply = valid.metadata + (valid.pixels as Data)
        let client = try client(service)
        let completed = expectation(description: "legacy native frame delivered")
        client.parseNative(data: Data("%PDF-direct-native".utf8), kind: DocumentNativeKind.receivedPDFPreview.rawValue, validate: { DocumentNaturalWire.decode($0) != nil }) { value in
            XCTAssertEqual(value, service.legacyReply)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(service.calls, 0)
        XCTAssertEqual(service.legacyCalls, 1)
    }
}
