import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
import BoundedMemory

private final class ReceivedPDFPartsService: FakeDocumentService {
    var offersParts = true, offersSurface = false, offersMapped = false, offersBuffers = false
    var bufferPreparations = 0, bufferCalls = 0, mappedCalls = 0, surfaceCalls = 0, calls = 0, legacyCalls = 0
    var outputBuffers: [IOSurface]?
    var bufferResponse: (Data?, Int32, NSData?) = (nil, -1, nil)
    var acknowledgements: [Int64] = []
    var bufferPreparationReply: (([IOSurface]?) -> Void)?
    var parts: (metadata: Data, pixels: NSData)?
    var legacyReply: Data?

    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(DocumentServiceXPC.prepareReceivedPDFBuffers(reply:)) || aSelector == #selector(DocumentServiceXPC.renderReceivedPDFBuffer(_:request:reply:)) { return offersBuffers }
        if aSelector == NSSelectorFromString("renderReceivedPDFMappedPreview:request:reply:") { return offersMapped }
        if aSelector == #selector(DocumentServiceXPC.renderReceivedPDFPreview(_:request:reply:)) { return offersParts }
        if aSelector == #selector(DocumentServiceXPC.renderReceivedPDFSurface(_:request:reply:)) { return offersSurface }
        return super.responds(to: aSelector)
    }
    @objc func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) { reply(true) }
    @objc func prepareReceivedPDFBuffers(reply: @escaping ([IOSurface]?) -> Void) {
        XCTAssertFalse(Thread.isMainThread); bufferPreparations += 1
        if let outputBuffers { reply(outputBuffers) } else { bufferPreparationReply = reply }
    }
    @objc func renderReceivedPDFBuffer(_ data: Data, request: Int64, reply: @escaping (Data?, Int32, NSData?) -> Void) {
        XCTAssertFalse(Thread.isMainThread); bufferCalls += 1
        reply(bufferResponse.0, bufferResponse.1, bufferResponse.2)
    }
    @objc func acknowledgeReceivedPDFSurface(_ request: Int64) { acknowledgements.append(request) }
    @objc func renderReceivedPDFMappedPreview(_ data: Data, request: Int64, reply: @escaping (Data?, NSData?) -> Void) {
        XCTAssertFalse(Thread.isMainThread); mappedCalls += 1; reply(parts?.metadata, parts?.pixels)
    }
    @objc func renderReceivedPDFSurface(_ data: Data, request: Int64, reply: @escaping (Data?, IOSurface?) -> Void) {
        XCTAssertFalse(Thread.isMainThread); surfaceCalls += 1; reply(nil, nil)
    }
    @objc func renderReceivedPDFPreview(_ data: Data, request: Int64, reply: @escaping (Data?, NSData?) -> Void) {
        XCTAssertFalse(Thread.isMainThread); calls += 1; reply(parts?.metadata, parts?.pixels)
    }
    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        legacyCalls += 1; reply(legacyReply)
    }
}

final class DocumentReceivedPDFPartsClientTests: XCTestCase {
    private func sampleParts() throws -> (metadata: Data, pixels: NSData) {
        try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 8, height: 8)), image: try makeTestImage()))
    }

    func testPrewarmedBufferRouteValidatesSlotsAndRecognitionLaneSkipsBuffers() throws {
        guard let first = DocumentReceivedPDFWire.makeBuffer(), let second = DocumentReceivedPDFWire.makeBuffer() else { throw XCTSkip("IOSurface unavailable") }
        let service = ReceivedPDFPartsService()
        service.offersBuffers = true; service.offersMapped = true; service.outputBuffers = [first, second]
        let parts = try sampleParts()
        XCTAssertTrue(BMSurfaceWrite(first as IOSurfaceRef, 0, parts.pixels as CFData, 0, parts.pixels.length))
        let metadata = try XCTUnwrap(DocumentReceivedPDFWire.bufferMetadata(parts.metadata, pixelCount: parts.pixels.length, capacity: first.allocationSize))
        service.bufferResponse = (metadata, 0, nil)
        let recognition = ReceivedPDFPartsService()
        recognition.offersBuffers = true
        let client = try makeTestClient(service: service, recognition: recognition)
        XCTAssertTrue(awaitCallback { client.prewarm(completion: $0) })
        XCTAssertEqual(recognition.bufferPreparations, 0)
        let page: DocumentPDFPage? = awaitCallback { done in client.renderReceivedPDFPreview(data: Data("%PDF-healthy".utf8)) { XCTAssertFalse(Thread.isMainThread); done($0) } }
        XCTAssertEqual(page?.image.width, 8)
        XCTAssertEqual(page?.image.dataProvider?.data as Data?, parts.pixels as Data)
        XCTAssertEqual(service.acknowledgements, [1])
        service.bufferResponse = (metadata, 2, nil)
        for _ in 0 ..< 2 { XCTAssertNil(awaitCallback { client.renderReceivedPDFPreview(data: Data("%PDF-invalid-slot".utf8), completion: $0) }) }
        XCTAssertEqual(service.bufferCalls, 2)
        service.bufferResponse = (metadata, 0, nil)
        XCTAssertNotNil(awaitCallback { client.renderReceivedPDFPreview(data: Data("%PDF-other".utf8), completion: $0) })
        XCTAssertEqual(service.bufferCalls, 3)
        XCTAssertEqual(service.mappedCalls, 0)

        let fallbackSvc = ReceivedPDFPartsService()
        fallbackSvc.offersBuffers = true; fallbackSvc.offersMapped = true; fallbackSvc.parts = parts
        let fallbackClient = try makeTestClient(service: fallbackSvc)
        let ready = expectation(description: "prewarm and buffer preparation")
        fallbackClient.prewarm { XCTAssertFalse(Thread.isMainThread); XCTAssertTrue($0); XCTAssertEqual(fallbackSvc.bufferPreparations, 1); ready.fulfill() }
        let prep = expectation(description: "buffer preparation requested")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { XCTAssertEqual(fallbackSvc.bufferPreparations, 1); fallbackSvc.bufferPreparationReply?(nil); prep.fulfill() }
        wait(for: [prep, ready], timeout: 2)
        XCTAssertNotNil(awaitCallback { fallbackClient.renderReceivedPDFPreview(data: Data("%PDF-preview".utf8), completion: $0) })
        XCTAssertEqual(fallbackSvc.mappedCalls, 1)
    }

    func testReceivedPreviewCapabilityNegotiationMalformedSplitsAndDirectNativeAPI() throws {
        let valid = try sampleParts()
        let cases: [(prewarm: Bool, mapped: Bool, surface: Bool, parts: Bool, payload: Bool, m: Int, s: Int, p: Int, ok: Bool)] = [
            (true, true, true, true, true, 1, 0, 0, true),
            (true, false, true, true, false, 0, 1, 0, false),
            (true, false, false, true, true, 0, 0, 1, true),
            (false, false, true, true, true, 0, 0, 1, true),
            (false, false, true, false, false, 0, 1, 0, false),
            (false, false, false, true, true, 0, 0, 1, true),
        ]
        for entry in cases {
            let service = ReceivedPDFPartsService()
            service.offersMapped = entry.mapped; service.offersSurface = entry.surface; service.offersParts = entry.parts
            if entry.payload { service.parts = valid }
            let client = try makeTestClient(service: service)
            if entry.prewarm { XCTAssertTrue(awaitCallback { client.prewarm(completion: $0) }) }
            let page: DocumentPDFPage? = awaitCallback { done in client.renderReceivedPDFPreview(data: Data("%PDF-preview".utf8)) { XCTAssertFalse(Thread.isMainThread); done($0) } }
            XCTAssertEqual(page != nil, entry.ok)
            if entry.ok { XCTAssertEqual(page?.image.width, 8); XCTAssertEqual(page?.imageSize, CGSize(width: 8, height: 8)) }
            XCTAssertEqual([service.mappedCalls, service.surfaceCalls, service.calls, service.legacyCalls], [entry.m, entry.s, entry.p, 0])
            XCTAssertEqual(client.admittedRequestCount, 0)
        }

        for missingMetadata in [false, true] {
            let service = ReceivedPDFPartsService()
            service.parts = missingMetadata ? (Data(), valid.pixels) : (valid.metadata, Data((valid.pixels as Data).dropLast()) as NSData)
            let client = try makeTestClient(service: service)
            for _ in 0 ..< 2 { XCTAssertNil(awaitCallback { client.renderReceivedPDFPreview(data: Data("%PDF-invalid-split".utf8), completion: $0) }) }
            XCTAssertEqual(service.calls, 1)
            service.parts = valid
            XCTAssertNotNil(awaitCallback { client.renderReceivedPDFPreview(data: Data("%PDF-valid-split".utf8), completion: $0) })
            XCTAssertEqual(service.calls, 2)
        }

        let legacySvc = ReceivedPDFPartsService()
        legacySvc.parts = valid
        legacySvc.legacyReply = valid.metadata + (valid.pixels as Data)
        let legacyClient = try makeTestClient(service: legacySvc)
        let direct: Data? = awaitCallback { legacyClient.parseNative(data: Data("%PDF-direct-native".utf8), kind: DocumentNativeKind.receivedPDFPreview.rawValue, validate: { DocumentNaturalWire.decode($0) != nil }, completion: $0) }
        XCTAssertEqual(direct, legacySvc.legacyReply)
        XCTAssertEqual([legacySvc.calls, legacySvc.legacyCalls], [0, 1])
    }
}
