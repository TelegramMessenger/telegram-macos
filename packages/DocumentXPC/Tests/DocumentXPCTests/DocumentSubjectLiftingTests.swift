import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class SuspectService: FakeDocumentService {
    var calls = 0
    var mark = DocumentLimits.boardSlotSuspect
    @objc func liftSubject(_ surface: IOSurface, request: Int64, colorSpace: Data, x: Double, y: Double, reply: @escaping (Data?, IOSurface?) -> Void) {
        calls += 1
        markCulpritAndInvalidate(mark: mark)
    }
}

@available(macOS 14.0, *)
final class DocumentSubjectLiftingTests: XCTestCase {
    private static let service = DocumentService(requiresSandbox: false)
    private static let listener: NSXPCListener = {
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        return listener
    }()

    private func makeClient() -> DocumentClient { DocumentClient { NSXPCConnection(listenerEndpoint: Self.listener.endpoint) } }
    private func makeSplitClient() -> DocumentClient { DocumentClient(recognitionConnection: { NSXPCConnection(listenerEndpoint: Self.listener.endpoint) }) { NSXPCConnection(listenerEndpoint: Self.listener.endpoint) } }

    private func emojiCanvas(_ size: CGSize, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), bgra: Bool = true, half: Bool = false, emojis: [(String, CGFloat, CGPoint)]) throws -> CGImage {
        try makeTestImage(width: Int(size.width), height: Int(size.height), space: space, bgra: bgra, half: half) { context in
            context.setFillColor(CGColor(srgbRed: 0.93, green: 0.93, blue: 0.9, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
            for (emoji, side, center) in emojis {
                let font = NSFont(name: "Apple Color Emoji", size: side) ?? NSFont.systemFont(ofSize: side)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: emoji, attributes: [.font: font]))
                context.textPosition = .zero
                let bounds = CTLineGetImageBounds(line, context)
                context.textPosition = CGPoint(x: center.x - bounds.midX, y: center.y - bounds.midY)
                CTLineDraw(line, context)
            }
        }
    }

    private func lift(_ client: DocumentClient, _ image: CGImage, at point: CGPoint?) -> DocumentLiftedSubject? {
        awaitCallback("lifted", timeout: 60) { done in _ = client.liftSubject(image: image, point: point, completion: done) }
    }

    private func direct(_ image: CGImage, at point: CGPoint?) -> DocumentLiftedSubject? {
        guard case let .some(.some(value)) = DocumentSubjectLifting.lift(image: image, point: point), let image = DocumentSubjectWire.image(metadata: value.subject, surface: value.surface) else { return nil }
        return DocumentLiftedSubject(image: image, rect: value.subject.rect)
    }

    func testColorSpacesMetadataAndSurfaceRowBounds() throws {
        for space in [CGColorSpaceCreateDeviceRGB(), CGColorSpace(name: CGColorSpace.sRGB)!, CGColorSpace(name: CGColorSpace.displayP3)!, CGColorSpace(name: CGColorSpace.adobeRGB1998)!] {
            let transport = try XCTUnwrap(DocumentSubjectWire.transport(space))
            XCTAssertTrue(CFEqual(transport.space, space))
            XCTAssertTrue(CFEqual(try XCTUnwrap(DocumentSubjectWire.decode(transport.data)), space))
        }
        XCTAssertEqual(try XCTUnwrap(DocumentSubjectWire.transport(CGColorSpaceCreateDeviceGray())).space.name, CGColorSpace.sRGB)
        for bad in [Data(), Data([9]), Data([0, 1]), Data([1]) + Data((CGColorSpace.genericGrayGamma2_2 as String).utf8), Data([2]) + Data(repeating: 7, count: 512)] {
            XCTAssertNil(DocumentSubjectWire.decode(bad))
        }
        for name in [CGColorSpace.extendedSRGB, CGColorSpace.extendedLinearSRGB, CGColorSpace.extendedDisplayP3] {
            XCTAssertEqual(try XCTUnwrap(DocumentSubjectWire.transport(CGColorSpace(name: name))).space.name, CGColorSpace.sRGB)
            XCTAssertNil(DocumentSubjectWire.decode(Data([1]) + Data((name as String).utf8)))
        }
        XCTAssertTrue(DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)).isValid)
        for bad in [
            DocumentSubject(width: 0, height: 20, rect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)),
            DocumentSubject(width: 10, height: 20000, rect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)),
            DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0.9, y: 0.1, width: 0.5, height: 0.5)),
            DocumentSubject(width: 10, height: 20, rect: CGRect(x: CGFloat.nan, y: 0.1, width: 0.5, height: 0.5)),
        ] { XCTAssertFalse(bad.isValid) }
        let surface = try XCTUnwrap(DocumentLimits.makeSurface(width: 10, height: 20))
        XCTAssertNil(DocumentSubjectWire.image(metadata: DocumentSubject(width: 11, height: 20, rect: CGRect(x: 0, y: 0, width: 1, height: 1)), surface: surface))
        XCTAssertNotNil(DocumentSubjectWire.image(metadata: DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0, y: 0, width: 1, height: 1)), surface: surface))
        let padded = try XCTUnwrap(IOSurface(properties: [.width: 10, .height: 20, .bytesPerElement: 4, .bytesPerRow: 4096, .pixelFormat: 0x52474241]))
        XCTAssertTrue(DocumentLimits.validSurface(padded))
        XCTAssertNil(DocumentSubjectWire.image(metadata: DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0, y: 0, width: 1, height: 1)), surface: padded))
    }

    func testServiceLiftMatchesDirectVisionAndHandlesExtendedEmptyAndMalformedInputs() throws {
        let size = CGSize(width: 1400, height: 800)
        let srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let client = makeClient()
        for (space, bgra) in [(CGColorSpaceCreateDeviceRGB(), true), (CGColorSpace(name: CGColorSpace.displayP3)!, false)] {
            let image = try emojiCanvas(size, space: space, bgra: bgra, emojis: [("🐶", 300, CGPoint(x: 350, y: 400)), ("🍎", 300, CGPoint(x: 1050, y: 400))])
            for point in [nil, CGPoint(x: 1050 / size.width, y: 0.5)] as [CGPoint?] {
                let expected = try XCTUnwrap(direct(image, at: point))
                let actual = try XCTUnwrap(lift(client, image, at: point))
                XCTAssertEqual(actual.rect, expected.rect)
                XCTAssertEqual(actual.image.width, expected.image.width)
                XCTAssertEqual(actual.image.height, expected.image.height)
                XCTAssertEqual(try normalizeRGBA(actual.image, space: srgb), try normalizeRGBA(expected.image, space: srgb))
            }
            XCTAssertGreaterThan(try XCTUnwrap(lift(client, image, at: CGPoint(x: 1050 / size.width, y: 0.5))).rect.minX * size.width, 700)
        }
        let extended = try emojiCanvas(CGSize(width: 1200, height: 900), space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedSRGB)), half: true, emojis: [("🐶", 360, CGPoint(x: 400, y: 450))])
        XCTAssertNotNil(lift(client, extended, at: nil))

        let flat = try makeTestImage(width: 600, height: 400, bgra: true) { $0.setFillColor(CGColor(gray: 0.5, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 600, height: 400)) }
        XCTAssertNil(lift(client, flat, at: nil))
        XCTAssertNil(lift(client, try makeTestImage(width: DocumentSubjectWire.maximumSide + 1, height: 4, bgra: true) { _ in }, at: nil))

        let session = DocumentSession(sandboxed: true)
        let done = expectation(description: "rejected")
        done.expectedFulfillmentCount = 2
        session.liftSubject(DocumentLimits.makeSurface(width: 64, height: 64)!, request: 1, colorSpace: Data([1]) + Data("nonsense".utf8), x: -1, y: -1) { XCTAssertNil($0); XCTAssertNil($1); done.fulfill() }
        session.liftSubject(DocumentLimits.makeSurface(width: 4, height: DocumentSubjectWire.maximumSide + 1)!, request: 2, colorSpace: DocumentSubjectWire.transport(nil)!.data, x: -1, y: -1) { XCTAssertNil($0); XCTAssertNil($1); done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    func testCrashMarkersAttributeLanesAndAmbiguousStrikesPoisonOnSecondHit() throws {
        let main = DocumentMarker(DocumentLimits.makeBoard()!)!, subject = DocumentMarker(DocumentLimits.makeBoard()!)!
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        for (marker, lane) in [(main, Int32(0)), (subject, Int32(1))] {
            Thread.detachNewThread {
                let prev = DocumentCrashMarker.enter(marker, lane: lane)
                entered.signal(); release.wait()
                if lane == 1 { DocumentCrashMarker.markCurrentAsCulprit() }
                prev(); finished.signal()
            }
        }
        main.value = DocumentLimits.boardSlotBusy; subject.value = DocumentLimits.boardSlotBusy
        entered.wait(); entered.wait(); release.signal(); release.signal(); finished.wait(); finished.wait()
        XCTAssertEqual(main.value, DocumentLimits.boardSlotBusy)
        XCTAssertEqual(subject.value, DocumentLimits.boardSlotCulprit)

        main.value = DocumentLimits.boardSlotBusy; subject.value = DocumentLimits.boardSlotBusy
        let prevMain = DocumentCrashMarker.enter(main, lane: 0)
        let ready = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { let prev = DocumentCrashMarker.enter(subject, lane: 1); ready.signal(); done.wait(); prev(); ready.signal() }
        ready.wait()
        awaitCallback("foreign thread") { finish in DispatchQueue.global().async { DocumentCrashMarker.markCurrentAsCulprit(); finish() } }
        done.signal(); ready.wait(); prevMain()
        XCTAssertEqual(main.value, DocumentLimits.boardSlotSuspect)
        XCTAssertEqual(subject.value, DocumentLimits.boardSlotSuspect)

        let ocr = DocumentMarker(DocumentLimits.makeBoard()!)!, liftMarker = DocumentMarker(DocumentLimits.makeBoard()!)!
        ocr.value = DocumentLimits.boardSlotBusy; liftMarker.value = DocumentLimits.boardSlotBusy
        let watchdog = DocumentWatchdog(limit: 60, terminate: {})
        let s1 = DispatchSemaphore(value: 0), s2 = DispatchSemaphore(value: 0), s3 = DispatchSemaphore(value: 0), s4 = DispatchSemaphore(value: 0), s5 = DispatchSemaphore(value: 0)
        Thread.detachNewThread { let prev = DocumentCrashMarker.enter(ocr, lane: 0); s1.signal(); s2.wait(); DocumentCrashMarker.markCurrentAsCulprit(); s3.signal(); s4.wait(); prev(); s5.signal() }
        s1.wait()
        let liftDone = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            watchdog.guarded(marker: nil) { s2.signal(); s3.wait() }
            XCTAssertEqual(ocr.value, DocumentLimits.boardSlotCulprit)
            ocr.value = DocumentLimits.boardSlotBusy; s4.signal(); s5.wait()
            watchdog.guarded(marker: liftMarker, lane: 1) { DocumentCrashMarker.markCurrentAsCulprit() }
            liftDone.signal()
        }
        liftDone.wait()
        XCTAssertEqual(ocr.value, DocumentLimits.boardSlotBusy)
        XCTAssertEqual(liftMarker.value, DocumentLimits.boardSlotCulprit)

        let service = SuspectService()
        let client = try makeTestClient(service: service, poisonFile: try makeTempPoisonFile(prefix: "subject-strike"), requiresBoard: true)
        client.backoff = 0.001
        let image = try emojiCanvas(CGSize(width: 64, height: 64), emojis: [])
        for _ in 0 ..< 3 { XCTAssertNil(lift(client, image, at: nil)) }
        XCTAssertEqual(service.calls, 2)
        let other = try emojiCanvas(CGSize(width: 64, height: 65), emojis: [])
        service.mark = DocumentLimits.boardSlotCulprit
        XCTAssertNil(lift(client, other, at: nil))
        XCTAssertNil(lift(client, other, at: nil))
        XCTAssertEqual(service.calls, 3)
    }

    func testWarmupPreemptionConcurrentRecognitionAndCancellation() throws {
        let arrived = DispatchSemaphore(value: 0)
        let entered = expectation(description: "warmup running")
        var arrivedWhileWarming = false
        DocumentSession.testSubjectWarmupEntered = { entered.fulfill(); arrivedWhileWarming = arrived.wait(timeout: .now() + 5) == .success }
        DocumentSession.testLiftReceived = { arrived.signal() }
        defer { DocumentSession.testSubjectWarmupEntered = nil; DocumentSession.testLiftReceived = nil }
        let dog = try emojiCanvas(CGSize(width: 1200, height: 900), emojis: [("🐶", 360, CGPoint(x: 400, y: 450))])
        let preemptClient = makeSplitClient()
        let preemptWarmed = expectation(description: "warm completion")
        preemptClient.prewarmSubjectLifting { _ in preemptWarmed.fulfill() }
        wait(for: [entered], timeout: 10)
        XCTAssertNotNil(lift(preemptClient, dog, at: nil))
        wait(for: [preemptWarmed], timeout: 10)
        XCTAssertTrue(arrivedWhileWarming)
        DocumentSession.testSubjectWarmupEntered = nil; DocumentSession.testLiftReceived = nil

        let split = makeSplitClient()
        XCTAssertTrue(awaitCallback("subject warmed", timeout: 60) { split.prewarmSubjectLifting(completion: $0) })
        let recognized = expectation(description: "recognized"), lifted = expectation(description: "lifted")
        _ = split.recognize(image: dog, mode: .textAndQR) { XCTAssertNotNil($0); recognized.fulfill() }
        _ = split.liftSubject(image: dog, point: nil) { XCTAssertNotNil($0); lifted.fulfill() }
        wait(for: [recognized, lifted], timeout: 60)

        let pending = makeSplitClient()
        let pendingWarm = expectation(description: "pending warm")
        pending.prewarmSubjectLifting { _ in pendingWarm.fulfill() }
        XCTAssertNotNil(lift(pending, dog, at: nil))
        wait(for: [pendingWarm], timeout: 60)
        XCTAssertNotNil(lift(pending, dog, at: nil))

        let client = makeClient()
        let late = expectation(description: "no completion")
        late.isInverted = true
        client.liftSubject(image: dog, point: nil) { _ in late.fulfill() }.cancel()
        wait(for: [late], timeout: 2)
        XCTAssertNotNil(lift(client, dog, at: nil))
    }
}
