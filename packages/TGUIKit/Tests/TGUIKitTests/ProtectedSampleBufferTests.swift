import Cocoa
import XCTest
import CoreVideo
import CoreMedia
@testable import TGUIKit

final class ProtectedSampleBufferTests: XCTestCase {
    private func image() -> CGImage {
        let context = CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(CGColor(srgbRed: 200.0 / 255.0, green: 100.0 / 255.0, blue: 50.0 / 255.0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 2))
        return context.makeImage()!
    }

    func testPixelBufferIsNativeBGRATaggedSRGB() {
        let image = self.image()
        let source = Array((image.dataProvider!.data! as Data).prefix(4))
        XCTAssertEqual(source, [50, 100, 200, 255])
        let buffer = image.cvPixelBuffer!
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA)
        let attached = CVBufferGetAttachment(buffer, kCVImageBufferCGColorSpaceKey, nil)?.takeUnretainedValue()
        XCTAssertTrue(CFEqual(attached, CGColorSpace(name: CGColorSpace.sRGB)!))
        XCTAssertNotNil(CVPixelBufferGetIOSurface(buffer))
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual([bytes[0], bytes[1], bytes[2], bytes[3]], source)
    }

    func testSampleBufferDisplaysImmediately() {
        let sample = self.image().cmSampleBuffer!
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)! as NSArray
        let first = attachments[0] as! NSDictionary
        XCTAssertEqual(first[kCMSampleAttachmentKey_DisplayImmediately] as? Bool, true)
    }
}
