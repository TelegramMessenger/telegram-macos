import BoundedInflate
import Foundation
import ImageDecodeHelperCore
import ImageDecodeIsolated
import PlatformServices
import XCTest

final class ImageDecodeIsolatedTests: XCTestCase {
    private let helpers = HeadlessIsolatedHelpers()
    private var requestedSeconds: [Double] = []

    private func solid(_ request: ImageDecodeRequest) -> DecodedImage? {
        let input = request.input
        if case let .index(index) = request.frame {
            return DecodedImage(width: 2, height: 1, pixels: [UInt8(truncatingIfNeeded: index), 0, 0, 255, 0, 0, 0, 255], frameCount: 3)
        }
        guard case let .milliseconds(time) = request.frame else { return nil }
        requestedSeconds.append(Double(time) / 1000)
        let words = String(decoding: input, as: UTF8.self).split(separator: "x").compactMap { Int($0) }
        guard words.count == 2 else { return nil }
        return DecodedImage(width: words[0], height: words[1], pixels: (0 ..< words[0] * words[1]).flatMap { [UInt8($0 % words[0] % 256), 20, 30, 255] })
    }

    private func client(_ answer: ((IsolatedHelperRequest) -> HeadlessIsolatedHelpers.Answer)? = nil) -> ImageDecodeIsolatedClient {
        let core = ImageDecodeHelperCore(decoder: { [unowned self] in solid($0) }, photo: { input, edge in
            switch String(decoding: input, as: UTF8.self) {
            case "photo": return EncodedPhoto(width: edge, height: 9, jpeg: Self.jpeg).map { .success($0) } ?? .failure(.internalError)
            case "huge photo": return .failure(.resourceLimit)
            default: return .failure(.unsupportedInput)
            }
        })
        helpers.handle(IsolatedHelper.imageDecode.name) { request, reply in
            if let answer { return reply(answer(request)) }
            switch core.answer(request) {
            case let .success(body): reply(.reply(body))
            case let .failure(code): reply(.failure(code))
            }
        }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.imageDecode)
        return ImageDecodeIsolatedClient(service: { service })
    }

    private func decode(_ client: ImageDecodeIsolatedClient, _ input: String, edge: Int, milliseconds: Int = 0) -> Result<DecodedImage, IsolatedServiceError> {
        let done = expectation(description: "decode")
        var outcome: Result<DecodedImage, IsolatedServiceError>?
        client.decode(Data(input.utf8), maximumEdge: edge, frameMilliseconds: milliseconds) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return outcome ?? .failure(.cancelled)
    }

    func testDecodesInTheHelperAndKeepsSmallImages() throws {
        let image = try decode(client(), "3x2", edge: 64, milliseconds: 1500).get()
        XCTAssertEqual([image.width, image.height], [3, 2])
        XCTAssertEqual(Array(image.pixels.prefix(8)), [0, 20, 30, 255, 1, 20, 30, 255])
        XCTAssertEqual(requestedSeconds, [1.5])
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.imageDecode.name), 1)
    }

    func testFitsLargeImagesIntoTheRequestedEdge() throws {
        let image = try decode(client(), "400x100", edge: 100).get()
        XCTAssertEqual([image.width, image.height], [100, 25])
        XCTAssertEqual(Array(image.pixels.prefix(8)), [2, 20, 30, 255, 6, 20, 30, 255])
    }

    func testFittingAveragesEverySourcePixelOnce() throws {
        for (width, height, edge) in [(7, 5, 3), (9, 1, 4), (1, 64, 5), (33, 31, 32)] {
            let source = try XCTUnwrap(DecodedImage(width: width, height: height, pixels: (0 ..< width * height * 4).map { UInt8($0 * 37 % 256) }))
            let image = ImageDecodeHelperCore.fitted(source, maximumEdge: edge)
            XCTAssertEqual(max(image.width, image.height), edge)
            XCTAssertEqual(image.pixels, (0 ..< image.width * image.height * 4).map { index in
                let x = index / 4 % image.width, y = index / 4 / image.width
                let rows = y * height / image.height ..< (y + 1) * height / image.height, columns = x * width / image.width ..< (x + 1) * width / image.width
                let cell = rows.flatMap { row in columns.map { Int(source.pixels[(row * width + $0) * 4 + index % 4]) } }
                return UInt8((cell.reduce(0, +) + cell.count / 2) / cell.count)
            })
        }
    }

    func testAveragesPremultipliedPixelsWhenFitting() {
        let source = DecodedImage(width: 2, height: 2, pixels: [255, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 255])!
        XCTAssertEqual(ImageDecodeHelperCore.fitted(source, maximumEdge: 1).pixels, [128, 0, 0, 128])
    }

    func testKeepsImageWhenMaximumEdgeIsNotPositive() {
        let source = DecodedImage(width: 2, height: 2, pixels: [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255])!
        XCTAssertEqual(ImageDecodeHelperCore.fitted(source, maximumEdge: 0), source)
        XCTAssertEqual(ImageDecodeHelperCore.fitted(source, maximumEdge: -1), source)
        XCTAssertEqual(ImageDecodeHelperCore.fitted(source, maximumEdge: .min), source)
    }

    func testRefusesBadRequestsBeforeTheHelper() {
        let client = self.client()
        XCTAssertEqual(decode(client, "", edge: 64).failure, .invalidRequest)
        XCTAssertEqual(decode(client, "1x1", edge: 0).failure, .invalidRequest)
        XCTAssertEqual(decode(client, "1x1", edge: ImageDecodeRequest.maximumEdge + 1).failure, .invalidRequest)
        XCTAssertEqual(helpers.receivedPayloads(of: IsolatedHelper.imageDecode.name).count, 0)
    }

    func testReportsUndecodableInput() {
        XCTAssertEqual(decode(client(), "not an image", edge: 64).failure, .rejected(.unsupportedInput))
    }

    func testRefusesCompromisedReplies() {
        func reply(width: UInt32, height: UInt32, bytes: Int) -> HeadlessIsolatedHelpers.Answer {
            var body = Data()
            for word in [0x494D4701, width, height, width * 4, 1, 1] { body.append(contentsOf: [UInt8(word >> 24), UInt8(word >> 16 & 0xFF), UInt8(word >> 8 & 0xFF), UInt8(word & 0xFF)]) }
            return .reply(body + Data(count: bytes))
        }
        XCTAssertNotNil(decode(client { _ in reply(width: 2, height: 2, bytes: 16) }, "2x2", edge: 8).success)
        XCTAssertEqual(decode(client { _ in reply(width: 16, height: 1, bytes: 64) }, "2x2", edge: 8).failure, .rejected(.internalError))
        XCTAssertEqual(decode(client { _ in reply(width: 2, height: 2, bytes: 15) }, "2x2", edge: 8).failure, .rejected(.internalError))
        XCTAssertEqual(decode(client { _ in reply(width: 0, height: 2, bytes: 0) }, "2x2", edge: 8).failure, .rejected(.internalError))
        XCTAssertEqual(decode(client { _ in .crash }, "2x2", edge: 8).failure?.isLost, true)
    }

    func testFrameIndexAndCountSurviveFittingAndTransport() throws {
        let client = self.client()
        func frame(_ index: Int, format: ImageDecodeRequest.Format = .gif) -> Result<DecodedImage, IsolatedServiceError> {
            let done = expectation(description: "frame")
            var result: Result<DecodedImage, IsolatedServiceError>?
            client.decode(Data("GIF89a".utf8), maximumEdge: 1, format: format, frame: .index(index)) {
                result = $0
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
            return result ?? .failure(.cancelled)
        }
        let image = try frame(2).get()
        XCTAssertEqual(image.pixels, [1, 0, 0, 255])
        XCTAssertEqual(image.frameCount, 3)
        XCTAssertEqual(frame(3).failure, .rejected(.unsupportedInput))
        XCTAssertEqual(frame(0, format: .jpeg).failure, .rejected(.unsupportedInput))
        XCTAssertEqual(frame(-1).failure, .invalidRequest)
        XCTAssertEqual(frame(ImageDecodeRequest.maximumFrames).failure, .invalidRequest)
    }

    func testRejectsUnknownRequestFieldsAndShortHeaders() throws {
        let request = try XCTUnwrap(ImageDecodeRequest(input: Self.jpeg, maximumEdge: 2, format: .jpeg, frame: .index(0)))
        let bytes = request.encode()
        XCTAssertEqual(ImageDecodeRequest(bytes), request)
        for offset in [0, 4, 8, 12, 16] {
            var bad = bytes
            bad[offset] = 0xff
            XCTAssertNil(ImageDecodeRequest(bad))
        }
        for end in 0 ... 20 { XCTAssertNil(ImageDecodeRequest(bytes.prefix(end))) }
    }

    func testClientRechecksLayoutAndFrameCount() throws {
        let image = try XCTUnwrap(DecodedImage(width: 2, height: 1, pixels: Array(repeating: 0, count: 8)))
        let bytes = ImageDecodeReply.encode(image)
        XCTAssertEqual(try decode(client { _ in .unchecked(bytes) }, "2x1", edge: 2).get(), image)
        let second = try XCTUnwrap(ImageDecodeRequest(input: Data("GIF89a".utf8), maximumEdge: 2, format: .gif, frame: .index(1)))
        XCTAssertNil(ImageDecodeReply.decode(bytes, for: second))
        var corrupted = [bytes.dropLast(), bytes + Data([0])]
        for offset in [0, 4, 8, 12, 16, 20, 23] {
            var bad = bytes
            bad[offset] = offset == 23 ? 0 : 0xff
            corrupted.append(bad)
        }
        for bad in corrupted {
            XCTAssertEqual(decode(client { _ in .unchecked(bad) }, "2x1", edge: 2).failure, .invalidReply)
        }
    }

    private static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 0xFF, 0xD9])

    private func photo(_ client: ImageDecodeIsolatedClient, _ input: String, edge: Int = 1280) -> Result<EncodedPhoto, IsolatedServiceError> {
        let done = expectation(description: "photo")
        var outcome: Result<EncodedPhoto, IsolatedServiceError>?
        client.photo(Data(input.utf8), maximumEdge: edge) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return outcome ?? .failure(.cancelled)
    }

    func testEncodesPhotosInTheHelper() throws {
        let photo = try photo(client(), "photo", edge: 640).get()
        XCTAssertEqual([photo.width, photo.height], [640, 9])
        XCTAssertEqual(photo.jpeg, Self.jpeg)
        XCTAssertEqual(self.photo(client(), "a document").failure, .rejected(.unsupportedInput))
        XCTAssertEqual(self.photo(client(), "huge photo").failure, .rejected(.resourceLimit))
        XCTAssertEqual(self.photo(client(), "").failure, .invalidRequest)
        XCTAssertEqual(self.photo(client(), "photo", edge: ImageDecodeRequest.maximumEdge + 1).failure, .invalidRequest)
    }

    func testRefusesPhotosFromACompromisedHelper() throws {
        let good = try XCTUnwrap(EncodedPhoto(width: 8, height: 8, jpeg: Self.jpeg)).encode()
        XCTAssertNotNil(photo(client { _ in .unchecked(good) }, "photo", edge: 8).success)
        XCTAssertEqual(photo(client { _ in .unchecked(good) }, "photo", edge: 7).failure, .invalidReply)
        for bad in [good.dropLast(), Data(count: 8) + Self.jpeg, good.prefix(8) + Data("GIF89a".utf8)] {
            XCTAssertEqual(photo(client { _ in .unchecked(bad) }, "photo", edge: 8).failure, .invalidReply)
        }
        XCTAssertEqual(photo(client { _ in .unchecked(good + Data(count: EncodedPhoto.maximumBytes)) }, "photo", edge: 8).failure?.isLost, true)
    }

    func testWritesAPNGWithStraightAlpha() throws {
        let image = DecodedImage(width: 2, height: 1, pixels: [64, 32, 0, 128, 10, 20, 30, 255])!
        let file = [UInt8](image.png())
        XCTAssertEqual(Array(file.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        XCTAssertEqual(Array(file.suffix(12)), [0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])
        XCTAssertEqual(Array(file[16 ..< 29]), [0, 0, 0, 2, 0, 0, 0, 1, 8, 6, 0, 0, 0])
        let length = file[33 ..< 37].reduce(0) { $0 << 8 | Int($1) }
        let compressed = Data(file[41 ..< 41 + length])
        let raw = try XCTUnwrap(BoundedInflate.decompress(compressed, format: .zlib, maximumOutputSize: 64))
        XCTAssertEqual([UInt8](raw), [0, 128, 64, 0, 128, 10, 20, 30, 255])
    }

    func testStoresLargeImagesInSeveralBlocks() throws {
        let image = DecodedImage(width: 200, height: 100, pixels: [UInt8](repeating: 255, count: 80_000))!
        let file = [UInt8](image.png())
        let length = file[33 ..< 37].reduce(0) { $0 << 8 | Int($1) }
        let raw = try XCTUnwrap(BoundedInflate.decompress(Data(file[41 ..< 41 + length]), format: .zlib, maximumOutputSize: 100_000))
        XCTAssertEqual(raw.count, 100 * 801)
    }
}

private extension Result {
    var failure: Failure? { if case let .failure(error) = self { return error } else { return nil } }
    var success: Success? { try? get() }
}

private extension IsolatedServiceError {
    var isLost: Bool {
        switch self {
        case .connectionLost, .protocolViolation: return true
        default: return false
        }
    }
}
