import AppKit
import SwiftSignalKit
import XCTest

struct Page { let image: CGImage; let imageSize: CGSize }
final class Request { var cancelled = false; func cancel() { cancelled = true } }
final class DocumentClient {
    static var fast = DocumentClient()
    var completion: ((Page?) -> Void)?
    let request = Request()
    var bytes: Data?
    func renderPDFNatural(data: Data, includeText: Bool, completion: @escaping (Page?) -> Void) -> Request {
        XCTAssertFalse(includeText)
        bytes = data
        self.completion = completion
        return request
    }
}
var rawImports = 0
var rasterImports = 0
func putToTemp(imageData: Data, compress: Bool, typeIdentifier: String?) -> Signal<String, NoError> {
    rawImports += 1
    return .single("bitmap")
}
func putToTemp(image: NSImage, compress: Bool) -> Signal<String, NoError> {
    rasterImports += 1
    return .single("raster")
}
final class Parser {
    __IMPORT__
}
final class SVGPasteTests: XCTestCase {
    override func setUp() { DocumentClient.fast = DocumentClient(); rawImports = 0; rasterImports = 0 }
    func testSVGWaitsForPixelsAndNeverImportsSourceInProcess() throws {
        var values: [String?] = []
        let data = Data("<svg/>".utf8)
        let disposable = Parser.importImage(imageData: data, typeIdentifier: "public.svg-image").start(next: { values.append($0) })
        XCTAssertEqual(DocumentClient.fast.bytes, data)
        XCTAssertEqual(rawImports, 0)
        XCTAssertTrue(values.isEmpty)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        DocumentClient.fast.completion?(Page(image: try XCTUnwrap(context.makeImage()), imageSize: CGSize(width: 1, height: 1)))
        XCTAssertEqual(values, ["raster"])
        XCTAssertEqual(rasterImports, 1)
        disposable.dispose()
    }
    func testServiceFailureReturnsPlaceholderWithoutFallback() {
        var values: [String?] = []
        let disposable = Parser.importImage(imageData: Data([1]), typeIdentifier: "public.svg-image").start(next: { values.append($0) })
        DocumentClient.fast.completion?(nil)
        XCTAssertEqual(values.count, 1)
        XCTAssertNil(values[0])
        XCTAssertEqual(rawImports, 0)
        XCTAssertEqual(rasterImports, 0)
        disposable.dispose()
    }
    func testCancellationSuppressesDelivery() {
        var delivered = false
        let disposable = Parser.importImage(imageData: Data([1]), typeIdentifier: "public.svg-image").start(next: { _ in delivered = true })
        disposable.dispose()
        XCTAssertTrue(DocumentClient.fast.request.cancelled)
        DocumentClient.fast.completion?(nil)
        XCTAssertFalse(delivered)
    }
    func testBitmapKeepsExistingRoute() {
        var value: String?
        let disposable = Parser.importImage(imageData: Data([1]), typeIdentifier: "public.png").start(next: { value = $0 })
        XCTAssertEqual(value, "bitmap")
        XCTAssertNil(DocumentClient.fast.bytes)
        XCTAssertEqual(rawImports, 1)
        disposable.dispose()
    }
}
