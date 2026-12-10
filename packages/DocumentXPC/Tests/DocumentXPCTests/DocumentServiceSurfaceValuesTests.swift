import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC

private final class SurfaceValuesService: NSObject, DocumentServiceXPC {
    var surface: IOSurface?
    var metadata: Data?
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(metadata, surface) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    final class Connection: NSXPCConnection {
        let service: SurfaceValuesService
        init(_ service: SurfaceValuesService) { self.service = service; super.init() }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }
}

final class DocumentServiceSurfaceValuesTests: XCTestCase {
    func testServiceValuesOnAReplySurfaceAreNeverRead() throws {
        guard DocumentLimits.makeBoard() != nil else { throw XCTSkip("IOSurface is unavailable") }
        let surface = try XCTUnwrap(DocumentLimits.makeSurface(width: 32, height: 16))
        let hostile = Data(repeating: 0x41, count: 4096) as CFData
        IOSurfaceSetValue(surface, kIOSurfaceICCProfile, hostile)
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, hostile)
        IOSurfaceSetValue(surface, "IOSurfaceGammaLevel" as CFString, 4.0 as CFNumber)
        let service = SurfaceValuesService()
        service.surface = surface
        service.metadata = DocumentWire.encode(DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 32, height: 16)))
        let client = DocumentClient { SurfaceValuesService.Connection(service) }
        let done = expectation(description: "natural page")
        var delivered: DocumentPDFPage?
        client.renderPDFNatural(data: Data([1]), includeText: false) { page in
            delivered = page
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        let page = try XCTUnwrap(delivered)
        for key in [kIOSurfaceICCProfile, kIOSurfaceColorSpace, "IOSurfaceGammaLevel" as CFString] {
            XCTAssertNil(IOSurfaceCopyValue(surface, key))
        }
        XCTAssertEqual(page.image.colorSpace?.name, CGColorSpace.sRGB)
        XCTAssertEqual(page.image.width, 32)
        XCTAssertEqual(page.image.height, 16)
        withExtendedLifetime(client) {}
    }
}
