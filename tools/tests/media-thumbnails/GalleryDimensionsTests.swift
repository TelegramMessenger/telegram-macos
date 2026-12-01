import XCTest
import AppKit
import SwiftSignalKit

struct Dimensions { let size: CGSize }
struct ResourceID { let stringRepresentation = "document" }
struct Resource { let id = ResourceID() }
struct Preview { let dimensions: Dimensions }
struct Media { var dimensions: Dimensions?; var previewRepresentations: [Preview] = []; let resource = Resource() }
struct ResourceData { let complete: Bool; let storagePath = "received.mov" }
final class MediaBox {
    let data = Promise<ResourceData>()
    func resourceData(_ resource: Resource) -> Signal<ResourceData, NoError> { data.get() }
}
struct Postbox { let mediaBox = MediaBox() }
struct Account { let postbox = Postbox() }
struct Context { let account = Account() }
enum PreviewValue { case image(NSImage?, Int?) }
struct GPreviewValueClass { let value: PreviewValue; init(_ value: PreviewValue) { self.value = value } }
let imports = Atomic(value: 0)
let cancelled = Atomic(value: 0)
var originalSize: CGSize? = CGSize(width: 1920, height: 1080)
var completeThumbnail: ((CGImage?) -> Void)?
func isolatedMediaThumbnail(path: String, maximumSize: CGSize, webm: Bool = false, identity: String? = nil, sourceSize: ((CGSize) -> Void)? = nil) -> Signal<CGImage?, NoError> {
    Signal { subscriber in
        _ = imports.modify { $0 + 1 }
        completeThumbnail = { if let size = originalSize { sourceSize?(size) }; subscriber.putNext($0); subscriber.putCompletion() }
        return ActionDisposable { _ = cancelled.modify { $0 + 1 } }
    }
}
extension CGSize {
    FITTED

}
final class Gallery {
    let context = Context()
    var media = Media()
    let dimensionsDisposable = MetaDisposable()
    var examinatedSize: CGSize?
    var hasRequested = true
    let size = Promise<NSSize>()
    let image = Promise<GPreviewValueClass>()
    let pagerSize = CGSize(width: 1600, height: 900)
    SIZING
    deinit { dimensionsDisposable.dispose() }
    DIMENSIONS
    REQUEST_DIMENSIONS
}
final class GalleryDimensionsTests: XCTestCase {
    override func setUp() { _ = imports.swap(0); _ = cancelled.swap(0); completeThumbnail = nil; originalSize = CGSize(width: 1920, height: 1080) }
    override func tearDown() { completeThumbnail = nil }

    func testMissingDimensionsUsePlaceholderWithoutParsing() {
        let gallery = Gallery()
        XCTAssertNil(gallery.dimensions)
        XCTAssertEqual(gallery.sizeValue, CGSize(width: 1600, height: 900))
        XCTAssertEqual(imports.with { $0 }, 0)
    }

    func testDocumentDimensionsArriveFromSafePixels() {
        let gallery = Gallery()
        gallery.requestDimensions()
        gallery.context.account.postbox.mediaBox.data.set(.single(ResourceData(complete: true)))
        XCTAssertEqual(imports.with { $0 }, 1)
        let done = expectation(description: "size")
        let disposable = gallery.size.get().start(next: { value in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(value, CGSize(width: 1600, height: 900))
            XCTAssertEqual(gallery.notFittedSize, CGSize(width: 1600, height: 900))
            XCTAssertEqual(gallery.dimensions, CGSize(width: 1920, height: 1080))
            done.fulfill()
        })
        let context = CGContext(data: nil, width: 800, height: 450, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        completeThumbnail?(context.makeImage())
        wait(for: [done], timeout: 1)
        disposable.dispose()
    }

    func testRotatedSourceDimensionsDetermineBothGallerySizes() {
        originalSize = CGSize(width: 1080, height: 1920)
        let gallery = Gallery()
        gallery.requestDimensions()
        gallery.context.account.postbox.mediaBox.data.set(.single(ResourceData(complete: true)))
        let done = expectation(description: "portrait")
        let disposable = gallery.size.get().start(next: { value in
            XCTAssertEqual(value, CGSize(width: 507, height: 900))
            XCTAssertEqual(gallery.notFittedSize, value)
            done.fulfill()
        })
        let context = CGContext(data: nil, width: 450, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        completeThumbnail?(context.makeImage())
        wait(for: [done], timeout: 1)
        disposable.dispose()
    }

    func testMissingSourceMetadataPreservesThePlaceholder() {
        originalSize = nil
        let gallery = Gallery()
        gallery.requestDimensions()
        gallery.context.account.postbox.mediaBox.data.set(.single(ResourceData(complete: true)))
        let context = CGContext(data: nil, width: 800, height: 450, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        completeThumbnail?(context.makeImage())
        XCTAssertNil(gallery.dimensions)
        XCTAssertEqual(gallery.sizeValue, gallery.pagerSize)
    }

    func testKnownDimensionsDoNotRequestAnotherThumbnail() {
        let gallery = Gallery()
        gallery.media.dimensions = Dimensions(size: CGSize(width: 1920, height: 1080))
        gallery.requestDimensions()
        gallery.context.account.postbox.mediaBox.data.set(.single(ResourceData(complete: true)))
        XCTAssertEqual(imports.with { $0 }, 0)
        XCTAssertEqual(gallery.dimensions, CGSize(width: 1920, height: 1080))
    }

    func testDisposalCancelsPendingDocumentAndSuppressesLateSize() {
        var gallery: Gallery? = Gallery()
        weak var weakGallery = gallery
        gallery?.requestDimensions()
        gallery?.context.account.postbox.mediaBox.data.set(.single(ResourceData(complete: true)))
        gallery = nil
        XCTAssertNil(weakGallery)
        XCTAssertEqual(cancelled.with { $0 }, 1)
        completeThumbnail?(nil)
    }
}
