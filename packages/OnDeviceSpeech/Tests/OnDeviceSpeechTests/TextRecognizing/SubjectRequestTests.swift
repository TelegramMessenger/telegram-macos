import DocumentXPC
import Foundation
import LoomCore
import PlatformServices
import SwiftSignalKit
import XCTest
#if os(macOS)
import MacPixels
#else
import Colors
#endif
@testable import OnDeviceSpeech

@available(macOS 14.0, *)
final class SubjectRequestTests: XCTestCase {
    private struct Asked: Equatable { let width: Int, height: Int, point: CGPoint? }
    private var client: DocumentClient!

    override func setUp() {
        super.setUp()
        client = TextRecognizing.documentClient
    }

    override func tearDown() {
        TextRecognizing.documentClient = client
        super.tearDown()
    }

    private func photo(_ width: Int, _ height: Int) throws -> LoomPixelImage {
        try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: width * height * 4)))?.cgImage)
    }

    private func cut(_ width: Int, _ height: Int, _ rect: CGRect) throws -> IsolatedMessage {
        #if os(macOS)
        let surface = DocumentLimits.makeSurface(width: width, height: height)
        #else
        let surface = DocumentSurface(width: width, height: height, bytesPerRow: width * 4, pixelFormat: DocumentSurface.rgbaFormat, pixels: Data(count: width * height * 4))
        #endif
        return try DocumentReply.picture(JSONEncoder().encode(DocumentSubject(width: width, height: height, rect: rect)), surface: XCTUnwrap(surface))
    }

    private func answer(_ reply: IsolatedMessage?, before: @escaping () -> Void = {}) -> () -> [Asked] {
        let asked = Atomic<[Asked]>(value: [])
        let service = HeadlessIsolatedHelpers.service(.documentRecognition, messageWork: { request, _ in
            guard let sent = DocumentRequest(request.message, as: request.operation), case let .liftSubject(point) = sent.kind, let surface = sent.surface else { return .success(IsolatedMessage(Data())) }
            _ = asked.modify { $0 + [Asked(width: surface.width, height: surface.height, point: point)] }
            before()
            return .success(reply ?? IsolatedMessage(Data()))
        })
        TextRecognizing.documentClient = DocumentClient { service }
        return { asked.with { $0 } }
    }

    private func lift(_ image: LoomPixelImage, at point: CGPoint? = nil) -> [TextRecognizing.Subject?] {
        let done = expectation(description: "lifted"), subjects = Atomic<[TextRecognizing.Subject?]>(value: [])
        let disposable = TextRecognizing.liftSubject(image, at: point).start(next: { subject in _ = subjects.modify { $0 + [subject] } }, completed: { done.fulfill() })
        wait(for: [done], timeout: 10)
        disposable.dispose()
        return subjects.with { $0 }
    }

    func testThePhotoAndThePointAreSentAndTheCutObjectComesBack() throws {
        let rect = CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25), point = CGPoint(x: 0.5, y: 0.625)
        let asked = answer(try cut(8, 4, rect))
        let subjects = lift(try photo(16, 16), at: point)
        XCTAssertEqual(asked(), [Asked(width: 16, height: 16, point: point)])
        XCTAssertEqual(subjects.count, 1)
        let subject = try XCTUnwrap(subjects.first ?? nil)
        XCTAssertEqual([subject.image.width, subject.image.height], [8, 4])
        XCTAssertEqual(subject.rect, rect)
    }

    func testALargePhotoIsMadeSmallerFirst() throws {
        let asked = answer(nil)
        _ = lift(try photo(5120, 64))
        _ = lift(try photo(2560, 64))
        XCTAssertEqual(asked(), [Asked(width: 2560, height: 32, point: nil), Asked(width: 2560, height: 64, point: nil)])
    }

    func testAPhotoWithoutAnObjectGivesNothing() throws {
        let asked = answer(nil)
        let subjects = lift(try photo(16, 16))
        XCTAssertEqual(asked().count, 1)
        XCTAssertEqual(subjects.count, 1)
        XCTAssertNil(subjects.first ?? nil)
    }

    func testNothingComesAfterCancelling() throws {
        let started = expectation(description: "asked"), held = DispatchSemaphore(value: 0)
        _ = answer(try cut(8, 4, CGRect(x: 0, y: 0, width: 0.5, height: 0.25)), before: { started.fulfill(); held.wait() })
        let events = Atomic(value: 0), count = { _ = events.modify { $0 + 1 } }
        let disposable = TextRecognizing.liftSubject(try photo(16, 16), at: nil).start(next: { _ in count() }, completed: count)
        wait(for: [started], timeout: 10)
        disposable.dispose()
        held.signal()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(events.with { $0 }, 0)
    }
}
