import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class SuspectService: NSObject, DocumentServiceXPC {
    final class Connection: NSXPCConnection {
        let service: SuspectService
        init(service: SuspectService) { self.service = service; super.init(); service.connection = self }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }

    weak var connection: NSXPCConnection?
    var board: IOSurface?
    var calls = 0
    var mark = DocumentLimits.boardSlotSuspect
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) { self.board = board }
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { reply(nil) }
    func cancel(_ request: Int64) {}
    func liftSubject(_ surface: IOSurface, request: Int64, colorSpace: Data, x: Double, y: Double, reply: @escaping (Data?, IOSurface?) -> Void) {
        calls += 1
        if let board { DocumentLimits.boardAddress(board)?.pointee = mark }
        connection?.invalidate()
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

    private func makeClient() -> DocumentClient {
        DocumentClient { NSXPCConnection(listenerEndpoint: Self.listener.endpoint) }
    }

    private func canvas(_ size: CGSize, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), bgra: Bool = true, draw: (CGContext) -> Void) -> CGImage {
        let info = bgra ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
        draw(context)
        return context.makeImage()!
    }

    private func emojiCanvas(_ size: CGSize, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), bgra: Bool = true, emojis: [(String, CGFloat, CGPoint)]) -> CGImage {
        canvas(size, space: space, bgra: bgra) { context in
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

    private func pixels(_ image: CGImage) -> Data {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: context.data!, count: image.width * image.height * 4)
    }

    private func lift(_ client: DocumentClient, _ image: CGImage, at point: CGPoint?) -> DocumentLiftedSubject? {
        let done = expectation(description: "lifted")
        var result: DocumentLiftedSubject?
        _ = client.liftSubject(image: image, point: point) { value in
            result = value
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        return result
    }

    private func direct(_ image: CGImage, at point: CGPoint?) -> DocumentLiftedSubject? {
        guard case let .some(.some(value)) = DocumentSubjectLifting.lift(image: image, point: point), let image = DocumentSubjectWire.image(metadata: value.subject, surface: value.surface) else { return nil }
        return DocumentLiftedSubject(image: image, rect: value.subject.rect)
    }

    func testColorSpacesSurviveTheWire() throws {
        let spaces = [CGColorSpaceCreateDeviceRGB(), CGColorSpace(name: CGColorSpace.sRGB)!, CGColorSpace(name: CGColorSpace.displayP3)!, CGColorSpace(name: CGColorSpace.adobeRGB1998)!]
        for space in spaces {
            let transport = try XCTUnwrap(DocumentSubjectWire.transport(space))
            XCTAssertTrue(CFEqual(transport.space, space))
            let decoded = try XCTUnwrap(DocumentSubjectWire.decode(transport.data))
            XCTAssertTrue(CFEqual(decoded, space), "\(space)")
        }
        let gray = try XCTUnwrap(DocumentSubjectWire.transport(CGColorSpaceCreateDeviceGray()))
        XCTAssertEqual(gray.space.name, CGColorSpace.sRGB)
        XCTAssertNil(DocumentSubjectWire.decode(Data()))
        XCTAssertNil(DocumentSubjectWire.decode(Data([9])))
        XCTAssertNil(DocumentSubjectWire.decode(Data([0, 1])))
        XCTAssertNil(DocumentSubjectWire.decode(Data([1]) + Data((CGColorSpace.genericGrayGamma2_2 as String).utf8)))
        XCTAssertNil(DocumentSubjectWire.decode(Data([2]) + Data(repeating: 7, count: 512)))
    }

    func testSubjectMetadataValidation() {
        XCTAssertTrue(DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)).isValid)
        XCTAssertFalse(DocumentSubject(width: 0, height: 20, rect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)).isValid)
        XCTAssertFalse(DocumentSubject(width: 10, height: 20000, rect: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)).isValid)
        XCTAssertFalse(DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0.9, y: 0.1, width: 0.5, height: 0.5)).isValid)
        XCTAssertFalse(DocumentSubject(width: 10, height: 20, rect: CGRect(x: CGFloat.nan, y: 0.1, width: 0.5, height: 0.5)).isValid)
        let surface = DocumentLimits.makeSurface(width: 10, height: 20)!
        XCTAssertNil(DocumentSubjectWire.image(metadata: DocumentSubject(width: 11, height: 20, rect: CGRect(x: 0, y: 0, width: 1, height: 1)), surface: surface))
        XCTAssertNotNil(DocumentSubjectWire.image(metadata: DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0, y: 0, width: 1, height: 1)), surface: surface))
    }

    func testServiceLiftMatchesDirectVisionPixelForPixel() throws {
        let size = CGSize(width: 1400, height: 800)
        let client = makeClient()
        for (space, bgra) in [(CGColorSpaceCreateDeviceRGB(), true), (CGColorSpace(name: CGColorSpace.displayP3)!, false)] {
            let image = emojiCanvas(size, space: space, bgra: bgra, emojis: [("🐶", 300, CGPoint(x: 350, y: 400)), ("🍎", 300, CGPoint(x: 1050, y: 400))])
            for point in [nil, CGPoint(x: 1050 / size.width, y: 0.5)] as [CGPoint?] {
                let expected = try XCTUnwrap(direct(image, at: point))
                let actual = try XCTUnwrap(lift(client, image, at: point))
                XCTAssertEqual(actual.rect, expected.rect)
                XCTAssertEqual(actual.image.width, expected.image.width)
                XCTAssertEqual(actual.image.height, expected.image.height)
                XCTAssertEqual(pixels(actual.image), pixels(expected.image))
            }
            let right = try XCTUnwrap(lift(client, image, at: CGPoint(x: 1050 / size.width, y: 0.5)))
            XCTAssertGreaterThan(right.rect.minX * size.width, 700)
        }
    }

    func testEmptyPhotoHasNoSubjectAndOversizedInputIsRejected() {
        let client = makeClient()
        let flat = canvas(CGSize(width: 600, height: 400)) { context in
            context.setFillColor(CGColor(gray: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        }
        XCTAssertNil(lift(client, flat, at: nil))
        let wide = canvas(CGSize(width: DocumentSubjectWire.maximumSide + 1, height: 4)) { _ in }
        XCTAssertNil(lift(client, wide, at: nil))
    }

    func testServiceRejectsMalformedRequests() {
        let session = DocumentSession(sandboxed: true)
        let surface = DocumentLimits.makeSurface(width: 64, height: 64)!
        let done = expectation(description: "rejected")
        done.expectedFulfillmentCount = 2
        session.liftSubject(surface, request: 1, colorSpace: Data([1]) + Data("nonsense".utf8), x: -1, y: -1) { data, reply in
            XCTAssertNil(data)
            XCTAssertNil(reply)
            done.fulfill()
        }
        let tall = DocumentLimits.makeSurface(width: 4, height: DocumentSubjectWire.maximumSide + 1)!
        session.liftSubject(tall, request: 2, colorSpace: DocumentSubjectWire.transport(nil)!.data, x: -1, y: -1) { data, reply in
            XCTAssertNil(data)
            XCTAssertNil(reply)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testCrashMarkersAttributeTheCrashingLaneOnly() {
        let main = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        let subject = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        defer { main.deallocate(); subject.deallocate() }
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        for (marker, lane) in [(main, Int32(0)), (subject, Int32(1))] {
            Thread.detachNewThread {
                let previous = DocumentCrashMarker.enter(marker, lane: lane)
                entered.signal()
                release.wait()
                if lane == 1 { DocumentCrashMarker.markCurrentAsCulprit() }
                DocumentCrashMarker.leave(previous, lane: lane)
                finished.signal()
            }
        }
        main.pointee = DocumentLimits.boardSlotBusy
        subject.pointee = DocumentLimits.boardSlotBusy
        entered.wait()
        entered.wait()
        release.signal()
        release.signal()
        finished.wait()
        finished.wait()
        XCTAssertEqual(main.pointee, DocumentLimits.boardSlotBusy)
        XCTAssertEqual(subject.pointee, DocumentLimits.boardSlotCulprit)

        main.pointee = DocumentLimits.boardSlotBusy
        subject.pointee = DocumentLimits.boardSlotBusy
        let previousMain = DocumentCrashMarker.enter(main, lane: 0)
        let ready = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let previous = DocumentCrashMarker.enter(subject, lane: 1)
            ready.signal()
            done.wait()
            DocumentCrashMarker.leave(previous, lane: 1)
            ready.signal()
        }
        ready.wait()
        let foreign = expectation(description: "foreign thread")
        DispatchQueue.global().async { DocumentCrashMarker.markCurrentAsCulprit(); foreign.fulfill() }
        wait(for: [foreign], timeout: 2)
        done.signal()
        ready.wait()
        DocumentCrashMarker.leave(previousMain, lane: 0)
        XCTAssertEqual(main.pointee, DocumentLimits.boardSlotSuspect)
        XCTAssertEqual(subject.pointee, DocumentLimits.boardSlotSuspect)
    }

    func testWarmupWithoutMarkerLeavesRecognitionLaneIntact() {
        let ocr = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        let lift = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        defer { ocr.deallocate(); lift.deallocate() }
        ocr.initialize(to: DocumentLimits.boardSlotBusy)
        lift.initialize(to: DocumentLimits.boardSlotBusy)
        let watchdog = DocumentWatchdog(limit: 60, terminate: {})
        let ocrEntered = DispatchSemaphore(value: 0)
        let ocrCrash = DispatchSemaphore(value: 0)
        let ocrCrashed = DispatchSemaphore(value: 0)
        let ocrLeave = DispatchSemaphore(value: 0)
        let ocrLeft = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let previous = DocumentCrashMarker.enter(ocr, lane: 0)
            ocrEntered.signal()
            ocrCrash.wait()
            DocumentCrashMarker.markCurrentAsCulprit()
            ocrCrashed.signal()
            ocrLeave.wait()
            DocumentCrashMarker.leave(previous, lane: 0)
            ocrLeft.signal()
        }
        ocrEntered.wait()
        let warmupDone = DispatchSemaphore(value: 0)
        let liftDone = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            watchdog.guarded(marker: nil) {
                ocrCrash.signal()
                ocrCrashed.wait()
            }
            XCTAssertEqual(ocr.pointee, DocumentLimits.boardSlotCulprit, "the recognition marker stays armed during a subject warmup")
            ocr.pointee = DocumentLimits.boardSlotBusy
            ocrLeave.signal()
            ocrLeft.wait()
            warmupDone.signal()
            watchdog.guarded(marker: lift, lane: 1) {
                DocumentCrashMarker.markCurrentAsCulprit()
            }
            liftDone.signal()
        }
        warmupDone.wait()
        liftDone.wait()
        XCTAssertEqual(ocr.pointee, DocumentLimits.boardSlotBusy, "a finished recognition is never blamed")
        XCTAssertEqual(lift.pointee, DocumentLimits.boardSlotCulprit)
    }

    func testAmbiguousCrashIsAStrikeAndASecondOnePoisons() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("subject-strike-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = SuspectService()
        let client = DocumentClient(poisonFile: directory.appendingPathComponent("poison")) { SuspectService.Connection(service: service) }
        client.backoff = 0.001
        let image = emojiCanvas(CGSize(width: 64, height: 64), emojis: [])
        for _ in 0 ..< 3 {
            XCTAssertNil(lift(client, image, at: nil))
        }
        XCTAssertEqual(service.calls, 2)
        let other = emojiCanvas(CGSize(width: 64, height: 65), emojis: [])
        service.mark = DocumentLimits.boardSlotCulprit
        XCTAssertNil(lift(client, other, at: nil))
        XCTAssertNil(lift(client, other, at: nil))
        XCTAssertEqual(service.calls, 3)
    }

    func testRunningWarmupIsPreemptedByALift() throws {
        let arrived = DispatchSemaphore(value: 0)
        let entered = expectation(description: "warmup running")
        var arrivedWhileWarming = false
        DocumentSession.testSubjectWarmupEntered = {
            entered.fulfill()
            arrivedWhileWarming = arrived.wait(timeout: .now() + 5) == .success
        }
        DocumentSession.testLiftReceived = { arrived.signal() }
        defer {
            DocumentSession.testSubjectWarmupEntered = nil
            DocumentSession.testLiftReceived = nil
        }
        let client = DocumentClient(recognitionConnection: { NSXPCConnection(listenerEndpoint: Self.listener.endpoint) }) { NSXPCConnection(listenerEndpoint: Self.listener.endpoint) }
        let warmed = expectation(description: "warm completion")
        client.prewarmSubjectLifting { _ in warmed.fulfill() }
        wait(for: [entered], timeout: 10)
        let image = emojiCanvas(CGSize(width: 1200, height: 900), emojis: [("🐶", 360, CGPoint(x: 400, y: 450))])
        XCTAssertNotNil(lift(client, image, at: nil))
        wait(for: [warmed], timeout: 10)
        XCTAssertTrue(arrivedWhileWarming)
    }

    func testExtendedRangeImagesFallBackToSRGB() throws {
        for name in [CGColorSpace.extendedSRGB, CGColorSpace.extendedLinearSRGB, CGColorSpace.extendedDisplayP3] {
            let transport = try XCTUnwrap(DocumentSubjectWire.transport(CGColorSpace(name: name)))
            XCTAssertEqual(transport.space.name, CGColorSpace.sRGB)
            XCTAssertNil(DocumentSubjectWire.decode(Data([1]) + Data((name as String).utf8)))
        }
        let size = CGSize(width: 1200, height: 900)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedSRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 16, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.93, green: 0.93, blue: 0.9, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let font = NSFont(name: "Apple Color Emoji", size: 360) ?? NSFont.systemFont(ofSize: 360)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "🐶", attributes: [.font: font]))
        context.textPosition = CGPoint(x: 220, y: 300)
        CTLineDraw(line, context)
        let image = try XCTUnwrap(context.makeImage())
        XCTAssertNotNil(lift(makeClient(), image, at: nil))
    }

    func testReplySurfaceRowsAreCappedToTheWidth() throws {
        let metadata = DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0, y: 0, width: 1, height: 1))
        let padded = try XCTUnwrap(IOSurface(properties: [.width: 10, .height: 20, .bytesPerElement: 4, .bytesPerRow: 4096, .pixelFormat: 0x52474241]))
        XCTAssertTrue(DocumentLimits.validSurface(padded))
        XCTAssertNil(DocumentSubjectWire.image(metadata: metadata, surface: padded))
        XCTAssertNotNil(DocumentSubjectWire.image(metadata: metadata, surface: try XCTUnwrap(DocumentLimits.makeSurface(width: 10, height: 20))))
    }

    func testLiftRunsAlongsideRecognitionOnItsOwnConnection() throws {
        let client = DocumentClient(recognitionConnection: { NSXPCConnection(listenerEndpoint: Self.listener.endpoint) }) { NSXPCConnection(listenerEndpoint: Self.listener.endpoint) }
        let warmed = expectation(description: "subject warmed")
        client.prewarmSubjectLifting { ready in
            XCTAssertTrue(ready)
            warmed.fulfill()
        }
        wait(for: [warmed], timeout: 60)
        let image = emojiCanvas(CGSize(width: 1400, height: 800), emojis: [("🐶", 300, CGPoint(x: 350, y: 400))])
        let recognized = expectation(description: "recognized")
        let lifted = expectation(description: "lifted")
        _ = client.recognize(image: image, mode: .textAndQR) { values in
            XCTAssertNotNil(values)
            recognized.fulfill()
        }
        _ = client.liftSubject(image: image, point: nil) { subject in
            XCTAssertNotNil(subject)
            lifted.fulfill()
        }
        wait(for: [recognized, lifted], timeout: 60)
    }

    func testLiftPreemptsAPendingWarmup() {
        let client = DocumentClient(recognitionConnection: { NSXPCConnection(listenerEndpoint: Self.listener.endpoint) }) { NSXPCConnection(listenerEndpoint: Self.listener.endpoint) }
        let image = emojiCanvas(CGSize(width: 1200, height: 900), emojis: [("🐶", 360, CGPoint(x: 400, y: 450))])
        let warmed = expectation(description: "warm completion")
        client.prewarmSubjectLifting { _ in warmed.fulfill() }
        XCTAssertNotNil(lift(client, image, at: nil))
        wait(for: [warmed], timeout: 60)
        XCTAssertNotNil(lift(client, image, at: nil))
    }

    func testCancelledLiftDeliversNothing() {
        let client = makeClient()
        let image = emojiCanvas(CGSize(width: 1200, height: 900), emojis: [("🐶", 360, CGPoint(x: 400, y: 450))])
        let late = expectation(description: "no completion")
        late.isInverted = true
        let request = client.liftSubject(image: image, point: nil) { _ in late.fulfill() }
        request.cancel()
        wait(for: [late], timeout: 2)
        XCTAssertNotNil(lift(client, image, at: nil))
    }
}
