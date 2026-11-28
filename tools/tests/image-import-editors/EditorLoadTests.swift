import AppKit
import ImageIO
import XCTest
import SwiftSignalKit
import ImageDecodeXPC
import ImageDecodeServer

private var editorClient: ImageDecodeClient!
public protocol AccountContextProtocol {}
private struct TestAccountContext: AccountContextProtocol {}
public struct EditedImageData { let originalUrl: URL }
public enum EditControllerSettings { case plain }

public final class EditImageModalController {
    let image: CGImage
    public init?(_ path: URL, context: any AccountContextProtocol, defaultData: EditedImageData? = nil, settings: EditControllerSettings = .plain, doneString: String? = nil, confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)? = nil, canCutOut: Bool = false, allowsAnimation: Bool = false, decodedImage: CGImage) {
        image = decodedImage
    }
__EDITOR_LOAD__
}

private let resourcesQueue = Queue(name: "EditorLoadTests")
private extension NSImage {
    var _cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}

final class EditorLoadTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: ImageDecodeService!

    override func setUp() {
        service = ImageDecodeService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        editorClient = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
    }

    override func tearDown() {
        editorClient = nil
        service.invalidateAll()
        listener.invalidate()
    }

    private func photo(orientation: Int = 1, width: Int = 4032, height: Int = 3024) throws -> URL {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [1, 0, 0, 1])))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func testExportReloadKeepsFullResolution() throws {
        let url = try photo()
        defer { try? FileManager.default.removeItem(at: url) }
        let data = EditedImageData(originalUrl: url)
        let done = expectation(description: "export source pixels")
        DispatchQueue.global().async {
            let stillImage: CGImage? = __STILL_EXPORT_IMAGE__
            let animatedImage: CGImage? = __ANIMATED_EXPORT_IMAGE__
            for image in [stillImage, animatedImage] {
                XCTAssertEqual(image?.width, 4032)
                XCTAssertEqual(image?.height, 3024)
                XCTAssertEqual(image?.colorSpace?.name, CGColorSpace.displayP3)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
    }

    func testModalLoadsTwelveMegapixelWideColorAtOriginalResolution() throws {
        let url = try photo()
        defer { try? FileManager.default.removeItem(at: url) }
        let done = expectation(description: "modal pixels")
        EditImageModalController.load(url, context: TestAccountContext()) { editor in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(editor?.image.width, 4032)
            XCTAssertEqual(editor?.image.height, 3024)
            XCTAssertEqual(editor?.image.colorSpace?.name, CGColorSpace.displayP3)
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
    }

    func testPreviewLoadsOrientedWideColorAtOriginalResolution() throws {
        let url = try photo(orientation: 6)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = EditedImageData(originalUrl: url)
__PREVIEW_DECODE__
        let done = expectation(description: "preview pixels")
        let disposable = decoded.start(next: { image in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(image?.width, 3024)
            XCTAssertEqual(image?.height, 4032)
            XCTAssertEqual(image?.colorSpace?.name, CGColorSpace.displayP3)
            done.fulfill()
        })
        wait(for: [done], timeout: 15)
        disposable.dispose()
    }

    func testEditorLargeWideColorOutputStaysWithinServiceLimits() throws {
        let url = try photo(width: 6000, height: 4000)
        defer { try? FileManager.default.removeItem(at: url) }
        let done = expectation(description: "bounded editor pixels")
        EditImageModalController.load(url, context: TestAccountContext()) { editor in
            guard let image = editor?.image else { XCTFail("large editor image must load"); done.fulfill(); return }
            XCTAssertEqual(image.colorSpace?.name, CGColorSpace.displayP3)
            XCTAssertEqual(image.bitsPerComponent, 8)
            XCTAssertGreaterThan(image.width * image.height, 8388608)
            XCTAssertLessThanOrEqual(max(image.width, image.height), ImageDecodeLimits.maximumSide)
            XCTAssertLessThanOrEqual(image.bytesPerRow * image.height, ImageDecodeLimits.maximumOutputBytes)
            XCTAssertEqual(Double(image.width) / Double(image.height), 1.5, accuracy: 0.001)
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
    }

    func testInvalidEditorImportCompletesOnceOnMain() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        try Data([1, 2, 3]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let done = expectation(description: "invalid editor import")
        done.assertForOverFulfill = true
        EditImageModalController.load(url, context: TestAccountContext()) { editor in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNil(editor)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }
}
