import LoomCore
import LoomUI
import MediaPlayerCore
import SwiftSignalKit
import XCTest
@testable import GalleryUI

final class FrameStepPreviewTests: XCTestCase {
    func testFrameStepPreviewSkipsWaitingForDataAndDeliversImage() throws {
        let expected = try XCTUnwrap(LoomBitmap.image([UInt8](repeating: 0, count: 64), width: 4, height: 4, bytesPerRow: 16, space: LoomRasterSpace.sRGB))
        let stream = Signal<MediaPlayerFramePreviewResult, NoError> { subscriber in
            subscriber.putNext(.waitingForData)
            subscriber.putNext(.image(expected))
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var received: LoomPixelImage?
        _ = firstFrameStepImage(from: stream).start(next: { image in
            received = image
        })
        XCTAssertTrue(received === expected)
    }
}
