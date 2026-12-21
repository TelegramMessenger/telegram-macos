import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
import BoundedMemory

private final class EmptyLedgerService: FakeDocumentService {
    enum Behavior { case success, malformed, culprit }
    var behavior = Behavior.success
    var calls = 0
    var dispatched: (() -> Void)?

    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        complete(surface: surface, value: DocumentWire.encode(DocumentPassportResult(passport: nil)), reply: reply)
    }
    override func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {
        complete(surface: surface, value: DocumentWire.encode([DocumentRecognition]()), reply: reply)
    }
    override func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) {
        complete(surface: nil, value: DocumentWire.encode(DocumentAttributedText(text: "ok", runs: [])), reply: reply)
    }
    private func complete(surface: IOSurface?, value: Data?, reply: @escaping (Data?) -> Void) {
        calls += 1
        dispatched?()
        switch behavior {
        case .success: reply(value)
        case .malformed: reply(Data([255]))
        case .culprit:
            if let surface { SurfaceBytes.write(Data(repeating: 0x5a, count: surface.bytesPerRow * surface.height), to: surface, at: 0) }
            markCulpritAndInvalidate()
        }
    }
}

final class DocumentEmptyPoisonOptimizationTests: XCTestCase {
    private func client(file: URL, service: EmptyLedgerService, hashed: @escaping (Int) -> Void = { _ in }) throws -> DocumentClient {
        #if !DEBUG
        throw XCTSkip("Digest instrumentation requires debug build")
        #else
        let client = try makeTestClient(service: service, poisonFile: file)
        client.testDidHashBytes = hashed
        client.backoff = 0.001
        return client
        #endif
    }

    private func specimen(width: Int = 71, height: Int = 41) throws -> CGImage {
        try makeTestImage(width: width, height: height) { context in
            context.setFillColor(NSColor.red.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        }
    }

    private func runText(_ client: DocumentClient, _ data: Data, _ format: DocumentTextFormat = .rtfd) -> DocumentAttributedText? {
        awaitCallback(timeout: 3) { client.importSanitizedText(data: data, format: format, completion: $0) }
    }

    private func runVision(_ client: DocumentClient, _ image: CGImage, _ mode: DocumentRecognitionMode = .text) -> [DocumentRecognition]? {
        awaitCallback(timeout: 3) { client.recognize(image: image, mode: mode, completion: $0) }
    }

    func testHealthyLargeDocumentAndSixKImageDeferDigestAndBoundScratch() throws {
        let service = EmptyLedgerService()
        var hashed = 0
        let client = try client(file: makeTempPoisonFile(prefix: "empty-poison"), service: service) { hashed += $0 }
        XCTAssertNotNil(runText(client, Data(repeating: 65, count: DocumentTextPolicy.maximumInputBytes)))
        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(hashed, 0)

        guard DocumentLimits.makeSurface(width: 6000, height: 3375) != nil else { throw XCTSkip("IOSurface unavailable") }
        service.dispatched = { XCTAssertEqual(client.admittedRequestBytes, 6000 * 3375 * 4 + IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, 6000 * 4) * 64) }
        XCTAssertNotNil(runVision(client, try specimen(width: 6000, height: 3375), .textAndQR))
        XCTAssertEqual(service.calls, 2)
        XCTAssertEqual(hashed, 0)
        XCTAssertEqual(client.admittedRequestBytes, 0)
    }

    func testFirstRejectionAndMutatedCrashPixelsHashAfterDispatchAndSurviveRestart() throws {
        let textFile = try makeTempPoisonFile(prefix: "empty-poison")
        let textService = EmptyLedgerService()
        textService.behavior = .malformed
        var hashed = 0
        let textClient = try client(file: textFile, service: textService) { hashed += $0 }
        textService.dispatched = { XCTAssertEqual(hashed, 0) }
        let input = Data("malformed payload".utf8)
        XCTAssertNil(runText(textClient, input))
        XCTAssertGreaterThan(hashed, 0)
        textService.behavior = .success
        textService.dispatched = nil
        XCTAssertNil(runText(try client(file: textFile, service: textService), input))
        XCTAssertEqual(textService.calls, 1)

        guard DocumentLimits.makeSurface(width: 71, height: 41) != nil else { throw XCTSkip("IOSurface unavailable") }
        for behavior in [EmptyLedgerService.Behavior.culprit, .malformed] {
            let file = try makeTempPoisonFile(prefix: "empty-poison-img")
            let service = EmptyLedgerService()
            service.behavior = behavior
            var imgHashed = 0
            let c = try client(file: file, service: service) { imgHashed += $0 }
            service.dispatched = { XCTAssertEqual(imgHashed, 0) }
            let image = try specimen()
            XCTAssertNil(runVision(c, image, .text))
            XCTAssertGreaterThan(imgHashed, 0)
            service.behavior = .success
            service.dispatched = nil
            XCTAssertNil(runVision(c, image, .qr))
            let restarted = try client(file: file, service: service)
            XCTAssertNil(runVision(restarted, image, .textAndQR))
            XCTAssertEqual(service.calls, 1)
            XCTAssertNotNil(runVision(restarted, try specimen(width: 72), .qr))
            XCTAssertEqual(service.calls, 2)
        }
    }

    func testPassportCrashIdentityIncludesOriginalPixelsAndModel() throws {
        guard DocumentLimits.makeSurface(width: 71, height: 41) != nil else { throw XCTSkip("IOSurface unavailable") }
        let file = try makeTempPoisonFile(prefix: "empty-poison")
        let service = EmptyLedgerService()
        service.behavior = .culprit
        var hashed = 0
        let c = try client(file: file, service: service) { hashed += $0 }
        service.dispatched = { XCTAssertEqual(hashed, 0) }
        let image = try specimen(), model = Data("model bytes".utf8)
        let first: Data? = awaitCallback { c.parseNative(data: model, kind: 2, image: image, validate: { _ in true }, completion: $0) }
        XCTAssertNil(first)
        XCTAssertGreaterThan(hashed, model.count + 71 * 41 * 4)
        service.behavior = .success
        service.dispatched = nil
        let restarted = try client(file: file, service: service)
        let blocked: Data? = awaitCallback { restarted.parseNative(data: model, kind: 2, image: image, validate: { _ in true }, completion: $0) }
        XCTAssertNil(blocked)
        XCTAssertEqual(service.calls, 1)
        let changedModel: Data? = awaitCallback { restarted.parseNative(data: Data("updated model".utf8), kind: 2, image: image, validate: { _ in true }, completion: $0) }
        XCTAssertNotNil(changedModel)
        let changedImage: Data? = awaitCallback { restarted.parseNative(data: model, kind: 2, image: try! specimen(width: 72), validate: { _ in true }, completion: $0) }
        XCTAssertNotNil(changedImage)
        XCTAssertEqual(service.calls, 3)
    }

    func testLiveClientsObserveAnotherClientsTextAndPixelAttributions() throws {
        let textFile = try makeTempPoisonFile(prefix: "empty-poison-live")
        let firstTextSvc = EmptyLedgerService(), secondTextSvc = EmptyLedgerService()
        var secondHashed = 0
        let firstText = try client(file: textFile, service: firstTextSvc)
        let secondText = try client(file: textFile, service: secondTextSvc) { secondHashed += $0 }
        XCTAssertNotNil(runText(secondText, Data("healthy".utf8), .rtf))
        XCTAssertEqual(secondHashed, 0)
        let input = Data("crashing input".utf8)
        firstTextSvc.behavior = .culprit
        XCTAssertNil(runText(firstText, input, .rtf))
        XCTAssertNil(runText(secondText, input, .html))
        XCTAssertGreaterThan(secondHashed, 0)
        XCTAssertEqual(firstTextSvc.calls, 1)
        XCTAssertEqual(secondTextSvc.calls, 1)

        guard DocumentLimits.makeSurface(width: 71, height: 41) != nil else { throw XCTSkip("IOSurface unavailable") }
        let imgFile = try makeTempPoisonFile(prefix: "empty-poison-pixel")
        let firstImgSvc = EmptyLedgerService(), secondImgSvc = EmptyLedgerService()
        var secondImgHashed = 0
        let firstImg = try client(file: imgFile, service: firstImgSvc)
        let secondImg = try client(file: imgFile, service: secondImgSvc) { secondImgHashed += $0 }
        let image = try specimen()
        XCTAssertNotNil(runVision(secondImg, image, .text))
        XCTAssertEqual(secondImgHashed, 0)
        firstImgSvc.behavior = .culprit
        XCTAssertNil(runVision(firstImg, image, .textAndQR))
        XCTAssertNil(runVision(secondImg, image, .qr))
        XCTAssertGreaterThan(secondImgHashed, 0)
        XCTAssertEqual(firstImgSvc.calls, 1)
        XCTAssertEqual(secondImgSvc.calls, 1)
    }

    func testScratchFailureUnavailableLedgerAndLockedWriteStayFailSafe() throws {
        #if DEBUG
        guard DocumentLimits.makeSurface(width: 71, height: 41) != nil else { throw XCTSkip("IOSurface unavailable") }
        let scratchSvc = EmptyLedgerService()
        let scratchClient = try client(file: makeTempPoisonFile(prefix: "empty-scratch"), service: scratchSvc)
        var attempted = false
        scratchClient.testMakePixelDigestContext = { _ in attempted = true; return nil }
        let image = try specimen()
        XCTAssertNil(runVision(scratchClient, image, .text))
        XCTAssertTrue(attempted)
        XCTAssertEqual(scratchSvc.calls, 0)
        XCTAssertEqual(scratchClient.admittedRequestBytes, 0)
        scratchClient.testMakePixelDigestContext = nil
        XCTAssertNotNil(runVision(scratchClient, image, .text))
        XCTAssertEqual(scratchSvc.calls, 1)
        #endif

        let obstruction = try makeTempPoisonFile(prefix: "empty-obstruct")
        try Data([1]).write(to: obstruction)
        let obsSvc = EmptyLedgerService()
        var obsHashed = 0
        let obsClient = try client(file: obstruction.appendingPathComponent("poison.bin"), service: obsSvc) { obsHashed += $0 }
        XCTAssertNotNil(runText(obsClient, Data("healthy".utf8), .rtf))
        XCTAssertGreaterThan(obsHashed, 0)
        try FileManager.default.removeItem(at: obstruction)
        obsHashed = 0
        XCTAssertNotNil(runText(obsClient, Data("healthy".utf8), .rtf))
        XCTAssertEqual(obsHashed, 0)

        let lockedFile = try makeTempPoisonFile(prefix: "empty-locked")
        _ = DocumentFailurePolicy(file: lockedFile)
        try withExclusiveSQLiteLock(file: lockedFile) { release in
            let service = EmptyLedgerService()
            service.behavior = .culprit
            var hashed = 0
            let c = try self.client(file: lockedFile, service: service) { hashed += $0 }
            let input = Data("pending poison".utf8)
            XCTAssertNil(runText(c, input, .rtf))
            service.behavior = .success
            hashed = 0
            XCTAssertNil(runText(c, input, .html))
            XCTAssertGreaterThan(hashed, 0)
            release()
            XCTAssertNil(runText(c, input, .rtf))
            XCTAssertNil(runText(try self.client(file: lockedFile, service: service), input, .rtfd))
            XCTAssertEqual(service.calls, 1)
        }
    }
}
