import AppKit
import MediaPlayerCore
import SwiftSignalKit
import XCTest
@testable import GalleryUI

final class FrameStepPreviewTests: XCTestCase {
    func testFrameStepPreviewSkipsWaitingForDataAndDeliversImage() throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        let expected = try XCTUnwrap(context.makeImage())
        let stream = Signal<MediaPlayerFramePreviewResult, NoError> { subscriber in
            subscriber.putNext(.waitingForData)
            subscriber.putNext(.image(expected))
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var received: CGImage?
        _ = firstFrameStepImage(from: stream).start(next: { image in
            received = image
        })
        XCTAssertNotNil(received)
    }
}
