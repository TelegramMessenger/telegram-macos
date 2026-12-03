import AppKit
import DocumentXPC
import IOSurface
import XCTest

__PROXY__

private class BasicService: NSObject, DocumentServiceXPC {
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { XCTFail("wrong import route"); reply(nil) }
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) {}
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) {}
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) {}
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {}
}
private final class LockdownService: BasicService {
    var received: (Data, Int64, Bool, String, String)?
    func importLockdownMarkdown(_ data: Data, request: Int64, arriving: Bool, imageWithAlt: String, image: String, reply: @escaping (Data?) -> Void) {
        received = (data, request, arriving, imageWithAlt, image)
        reply(Data("service reply".utf8))
    }
}
final class LabProxyTests: XCTestCase {
    func testLockdownReachesServiceWithOriginalPayloadAndPolicy() {
        let service = LockdownService()
        let proxy: DocumentServiceXPC = Proxy(service: service, owner: ServiceConnection(serviceName: "unused"))
        let data = Data("![caption](https://example.org/image)".utf8)
        var replies = 0
        proxy.importLockdownMarkdown?(data, request: 42, arriving: true, imageWithAlt: "Image %@", image: "Image") {
            replies += 1
            XCTAssertEqual($0, Data("service reply".utf8))
        }
        XCTAssertEqual(replies, 1)
        XCTAssertEqual(service.received?.0, data)
        XCTAssertEqual(service.received?.1, 42)
        XCTAssertEqual(service.received?.2, true)
        XCTAssertEqual(service.received?.3, "Image %@")
        XCTAssertEqual(service.received?.4, "Image")
    }
    func testUnavailableLockdownMethodCompletesOnceWithoutOtherParser() {
        let proxy: DocumentServiceXPC = Proxy(service: BasicService(), owner: ServiceConnection(serviceName: "unused"))
        var replies = 0
        proxy.importLockdownMarkdown?(Data([1]), request: 1, arriving: false, imageWithAlt: "%@", image: "Image") {
            replies += 1
            XCTAssertNil($0)
        }
        XCTAssertEqual(replies, 1)
    }
}
