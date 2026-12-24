import PlatformServices
import MacPixels
import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer
import PlatformServices

@available(macOS 14.0, *)
final class DocumentSubjectLiftingTests: XCTestCase {
    private func makeClient() -> DocumentClient {
        let documents = DocumentService.headless(), recognition = DocumentService.headless(.documentRecognition)
        return DocumentClient(recognition: { recognition }) { documents }
    }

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
        guard case let .some(.some(value)) = DocumentSubjectLifting.lift(image: image, point: point), let metadata = DocumentWire.encode(value.subject) else { return nil }
        return DocumentSubjectWire.lifted(metadata, surface: value.surface)
    }

    func testColorSpacesMetadataAndSurfaceRowBounds() throws {
        for space in [CGColorSpaceCreateDeviceRGB(), CGColorSpace(name: CGColorSpace.sRGB)!, CGColorSpace(name: CGColorSpace.displayP3)!, CGColorSpace(name: CGColorSpace.adobeRGB1998)!] {
            let transport = try XCTUnwrap(DocumentSubjectWire.transport(PlatformColorSpace(space)))
            XCTAssertTrue(CFEqual(try XCTUnwrap(transport.space.cgColorSpace), space))
            XCTAssertTrue(CFEqual(try XCTUnwrap(DocumentSubjectWire.decode(transport.data)?.cgColorSpace), space))
        }
        XCTAssertEqual(try XCTUnwrap(DocumentSubjectWire.transport(PlatformColorSpace(CGColorSpaceCreateDeviceGray()))).space, .sRGB)
        for bad in [Data(), Data([9]), Data([0, 1]), Data([1]) + Data((CGColorSpace.genericGrayGamma2_2 as String).utf8), Data([2]) + Data(repeating: 7, count: 512)] {
            XCTAssertNil(DocumentSubjectWire.decode(bad))
        }
        for name in [CGColorSpace.extendedSRGB, CGColorSpace.extendedLinearSRGB, CGColorSpace.extendedDisplayP3] {
            XCTAssertEqual(try XCTUnwrap(DocumentSubjectWire.transport(CGColorSpace(name: name).flatMap(PlatformColorSpace.init))).space, .sRGB)
            XCTAssertNil(DocumentSubjectWire.decode(Data([1]) + Data((name as String).utf8)))
        }
        let surface = try XCTUnwrap(DocumentLimits.makeSurface(width: 10, height: 20))
        XCTAssertNil(DocumentSubjectWire.lifted(DocumentWire.encode(DocumentSubject(width: 11, height: 20, rect: CGRect(x: 0, y: 0, width: 1, height: 1)))!, surface: surface))
        XCTAssertNotNil(DocumentSubjectWire.lifted(DocumentWire.encode(DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0, y: 0, width: 1, height: 1)))!, surface: surface))
        let padded = try XCTUnwrap(IOSurface(properties: [.width: 10, .height: 20, .bytesPerElement: 4, .bytesPerRow: 4096, .pixelFormat: 0x52474241]))
        XCTAssertTrue(DocumentLimits.validSurface(padded))
        XCTAssertNil(DocumentSubjectWire.lifted(DocumentWire.encode(DocumentSubject(width: 10, height: 20, rect: CGRect(x: 0, y: 0, width: 1, height: 1)))!, surface: padded))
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
                XCTAssertEqual(try normalizeRGBA(XCTUnwrap(actual.image.cgImage), space: srgb), try normalizeRGBA(XCTUnwrap(expected.image.cgImage), space: srgb))
            }
            XCTAssertGreaterThan(try XCTUnwrap(lift(client, image, at: CGPoint(x: 1050 / size.width, y: 0.5))).rect.minX * size.width, 700)
        }
        let extended = try emojiCanvas(CGSize(width: 1200, height: 900), space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedSRGB)), half: true, emojis: [("🐶", 360, CGPoint(x: 400, y: 450))])
        XCTAssertNotNil(lift(client, extended, at: nil))

        let flat = try makeTestImage(width: 600, height: 400, bgra: true) { $0.setFillColor(CGColor(gray: 0.5, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 600, height: 400)) }
        XCTAssertNil(lift(client, flat, at: nil))
        XCTAssertNil(lift(client, try makeTestImage(width: DocumentSubjectWire.maximumSide + 1, height: 4, bgra: true) { _ in }, at: nil))

        let service = DocumentService.headless(.documentRecognition)
        for space in [Data([1]) + Data("nonsense".utf8), Data([9])] {
            let hostile = DocumentRequest(.liftSubject(nil), data: space, surface: DocumentLimits.makeSurface(width: 64, height: 64))
            let result: Result<IsolatedMessage, IsolatedServiceError> = try awaitCallback(timeout: 5) { [message = XCTUnwrap(hostile.message)] done in
                service.submit(DocumentOperation.liftSubject.id, message: message, timeout: 5, priority: .user, completion: done)
            }
            XCTAssertEqual(result.map(\.data), .failure(.rejected(.internalError)))
        }
    }

    func testALiftRegistersItsCancellation() throws {
        let surface = try XCTUnwrap(DocumentClient.surface(PlatformImage(makeTestImage(width: 64, height: 64)), space: .deviceRGB))
        let space = try XCTUnwrap(DocumentSubjectWire.transport(.deviceRGB))
        var registered: [Bool] = []
        _ = DocumentParser.previews.reply(to: .liftSubject(nil), data: space.data, surface: surface, whenCancelled: { registered.append($0 != nil) })
        XCTAssertEqual(registered, [true, true, false])
    }

    func testWarmUpYieldsToALiftAndRecognitionRunsBesideIt() throws {
        let dog = try emojiCanvas(CGSize(width: 1200, height: 900), emojis: [("🐶", 360, CGPoint(x: 400, y: 450))])
        let warmed = makeClient()
        XCTAssertTrue(awaitCallback("subject warmed", timeout: 60) { warmed.prewarmSubjectLifting(completion: $0) })
        let recognized = expectation(description: "recognized"), lifted = expectation(description: "lifted")
        _ = warmed.recognize(image: dog, mode: .textAndQR) { XCTAssertNotNil($0); recognized.fulfill() }
        _ = warmed.liftSubject(image: dog, point: nil) { XCTAssertNotNil($0); lifted.fulfill() }
        wait(for: [recognized, lifted], timeout: 60)

        let pending = makeClient(), resolved = expectation(description: "warm-up resolved")
        pending.prewarmSubjectLifting { _ in resolved.fulfill() }
        XCTAssertNotNil(lift(pending, dog, at: nil))
        wait(for: [resolved], timeout: 60)

        let silent = expectation(description: "cancelled lift stays silent")
        silent.isInverted = true
        pending.liftSubject(image: dog, point: nil) { _ in silent.fulfill() }.cancel()
        wait(for: [silent], timeout: 1)
        XCTAssertNotNil(lift(pending, dog, at: nil))
    }
}
