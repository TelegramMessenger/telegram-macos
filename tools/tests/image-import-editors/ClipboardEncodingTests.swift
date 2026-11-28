import XCTest
import AppKit
import ImageIO
import CoreServices
import SwiftSignalKit
import ImageDecodeXPC
import ImageDecodeServer

private let resourcesQueue = Queue(name: "test.clipboard.encoding")
private extension NSImage {
    var _cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}
private extension String {
    var nsstring: NSString { self as NSString }
}
private func compressImageToJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
    NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: quality])
}

__ENCODER__

final class ClipboardEncodingTests: XCTestCase {
    func testExtendedClipboardPixelsUseLosslessFloatEncoding() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 8, bitsPerComponent: 16, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [-0.2, 1.1, 0.1, 1])))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 8))
        let pixels = try XCTUnwrap(context.makeImage())
        let image = NSImage(cgImage: pixels, size: CGSize(width: 16, height: 8))
        let done = expectation(description: "extended clipboard encoding")
        let disposable = putToTemp(image: image, compress: false, typeIdentifier: "public.png").start(next: { path in
            defer { try? FileManager.default.removeItem(atPath: path); done.fulfill() }
            guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                XCTFail("extended encoded raster unavailable")
                return
            }
            XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.tiff")
            XCTAssertTrue(decoded.bitmapInfo.contains(.floatComponents))
            var components = [Float](repeating: 0, count: 4)
            components.withUnsafeMutableBytes { bytes in
                let output = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 32, bytesPerRow: 16, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                output.draw(decoded, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertEqual(components[0], -0.2, accuracy: 0.002)
            XCTAssertEqual(components[1], 1.1, accuracy: 0.002)
        })
        wait(for: [done], timeout: 5)
        disposable.dispose()
    }

    func testIsolatedTransparentRasterPreservesClipboardEncodingAndPixels() throws {
        let service = ImageDecodeService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { service.invalidateAll(); listener.invalidate() }
        let client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: listener.endpoint) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 24, bitsPerComponent: 8, bytesPerRow: 160, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 24))
        let image = try XCTUnwrap(context.makeImage())
        for type in ["public.png", "public.tiff"] {
            let data = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            let done = expectation(description: type)
            let disposable = MetaDisposable()
            isolatedImage(data: data as Data, client: client) { decoded in
                guard let decoded else { XCTFail("isolated raster unavailable"); done.fulfill(); return }
                disposable.set(putToTemp(image: decoded, compress: false, typeIdentifier: type).start(next: { path in
                    defer { try? FileManager.default.removeItem(atPath: path); done.fulfill() }
                    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let pixels = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                        XCTFail("encoded raster unavailable")
                        return
                    }
                    XCTAssertEqual(CGImageSourceGetType(source) as String?, type)
                    XCTAssertEqual(pixels.width, 40)
                    XCTAssertEqual(pixels.height, 24)
                    let bitmap = NSBitmapImageRep(cgImage: pixels)
                    XCTAssertEqual(bitmap.colorAt(x: 10, y: 12)?.alphaComponent ?? 0, 1, accuracy: 0.01)
                    XCTAssertEqual(bitmap.colorAt(x: 30, y: 12)?.alphaComponent ?? 1, 0, accuracy: 0.01)
                }))
            }
            wait(for: [done], timeout: 5)
            disposable.dispose()
        }
    }
}
