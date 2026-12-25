import XCTest
import Foundation
@testable import ImageDecodeXPC

final class RemoteImageSourceTests: ImageDecodeLiveTestCase {
    func testRemoteImageSourceReusesMetadataFromDecodeAndPreservesOnNoOpUpdate() throws {
        let data = try makeEncodedImage(width: 32, height: 24)
        let client = self.client!
        onBackground(timeout: 5) {
            guard let source = remoteImageSourceCreateWithData(data, client: client) else { return XCTFail("failed to create source") }
            let sentBefore = ImageDecodeClient.sentCount
            XCTAssertNotNil(remoteImageSourceCreateImageAtIndex(source, 0, nil))
            let sentAfterDecode = ImageDecodeClient.sentCount
            XCTAssertGreaterThan(sentAfterDecode, sentBefore)
            XCTAssertEqual(remoteImageSourceGetCount(source), 1)
            XCTAssertEqual(remoteImageSourceGetType(source), "public.png")
            let props = remoteImageSourceCopyPropertiesAtIndex(source, 0)
            XCTAssertEqual(props?["PixelWidth"] as? Int, 32)
            XCTAssertEqual(props?["PixelHeight"] as? Int, 24)
            XCTAssertEqual(ImageDecodeClient.sentCount, sentAfterDecode)

            let incremental = RemoteImageSource(data: Data(), incremental: true, client: client)
            incremental.update(data, complete: true)
            XCTAssertEqual(remoteImageSourceGetCount(incremental), 1)
            let sentAfterFirst = ImageDecodeClient.sentCount
            incremental.update(data, complete: true)
            XCTAssertEqual(remoteImageSourceGetCount(incremental), 1)
            XCTAssertEqual(ImageDecodeClient.sentCount, sentAfterFirst)
        }
    }
}
