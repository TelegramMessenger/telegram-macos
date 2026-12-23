#if os(Linux) || os(Windows)
import Foundation
import ImageDecodeIsolated
import IsolatedProcess
import PlatformServices
import XCTest

final class ClientImageDecodeTests: XCTestCase {
    func testIsolatedFrameSelection() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let backend = ProcessIsolatedBackend(directory: directory)
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        let client = ImageDecodeIsolatedClient(service: { service })
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../host/media/fixtures").standardized
        func decode(_ data: Data, _ format: ImageDecodeRequest.Format, _ frame: ImageDecodeRequest.Frame) throws -> DecodedImage {
            let done = expectation(description: "decode")
            var result: Result<DecodedImage, IsolatedServiceError>?
            client.decode(data, maximumEdge: 32, format: format, frame: frame) {
                result = $0
                done.fulfill()
            }
            wait(for: [done], timeout: 12)
            return try XCTUnwrap(result).get()
        }
        for (file, format) in [("sample.jpg", ImageDecodeRequest.Format.jpeg), ("sample.webp", .webP), ("sample.png", .png), ("sample.gif", .gif)] {
            let data = try Data(contentsOf: fixtures.appendingPathComponent(file))
            let first = try decode(data, format, .index(0))
            XCTAssertEqual([first.width, first.height, first.frameCount], [32, 24, format == .gif ? 4 : 1])
            XCTAssertEqual(first, try decode(data, .automatic, .milliseconds(0)))
            if format == .gif {
                let last = try decode(data, format, .index(3))
                XCTAssertNotEqual(first.pixels, last.pixels)
                XCTAssertEqual(last, try decode(data, format, .milliseconds(999)))
            }
            XCTAssertThrowsError(try decode(data, format, .index(first.frameCount))) { error in
                XCTAssertEqual(error as? IsolatedServiceError, .rejected(.unsupportedInput))
            }
            XCTAssertThrowsError(try decode(data.prefix(12), format, .index(0))) { error in
                XCTAssertEqual(error as? IsolatedServiceError, .rejected(.unsupportedInput))
            }
        }
    }
}
#endif
