import XCTest
import IOSurface
import libphonenumber
@testable import DocumentXPC
@testable import DocumentServer

private final class NativePhoneLoopback: NSObject, DocumentServiceXPC {
    private let lock = NSLock()
    private var received: [(Int32, Data)] = []

    var requests: [(Int32, Data)] {
        lock.lock()
        defer { lock.unlock() }
        return received
    }

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func cancel(_ request: Int64) {}

    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        lock.lock()
        received.append((kind, data))
        lock.unlock()
        reply(DocumentNativeParser.parse(data: data, kind: kind, surface: surface))
    }

    final class Connection: NSXPCConnection {
        private let service: NativePhoneLoopback
        init(service: NativePhoneLoopback) {
            self.service = service
            super.init()
        }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }
}

final class DocumentPhoneClientSequenceTests: XCTestCase {
    func testLabPhoneSequenceTraversesClientNativeParserWireAndCacheAfterVCards() throws {
        #if !DEBUG
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        let service = NativePhoneLoopback()
        let client = DocumentClient { NativePhoneLoopback.Connection(service: service) }
        #if DEBUG
        client.requiresBoard = false
        #endif
        let contact = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\nORG:Telegram\r\nTITLE:Developer\r\nTEL;TYPE=CELL:12025550123\r\nEMAIL;TYPE=HOME:alice@example.org\r\nURL:https://telegram.org\r\nADR;TYPE=HOME:;;1 Example St;Dubai;;;United Arab Emirates\r\nBDAY:19900102\r\nEND:VCARD\r\n".utf8)
        let utility = NBPhoneNumberUtil()
        let contactPhone = try utility.format(utility.parse("+12025550123", defaultRegion: nil), numberFormat: .INTERNATIONAL)
        for index in 0 ..< 34 {
            let done = expectation(description: "vCard \(index)")
            client.parseContact(data: contact) { result in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(result?.fields.first(where: { $0.kind == .phone })?.value, contactPhone)
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
        }
        XCTAssertNil(client.cachedPhone("12025550123"))
        let numbers = (0 ..< 34).map { String(12025550100 + $0) }
        var expected: [String: String] = [:]
        for number in numbers {
            let formatted = try utility.format(utility.parse("+" + number, defaultRegion: nil), numberFormat: .INTERNATIONAL)
            expected[number] = formatted
            let done = expectation(description: "phone \(number)")
            client.formatPhone(number) { result in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(result, formatted, number)
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
            XCTAssertEqual(client.cachedPhone(number), formatted)
            XCTAssertEqual(client.admittedRequestCount, 0)
        }
        let requests = service.requests
        XCTAssertEqual(requests.count, 68)
        XCTAssertEqual(requests.prefix(34).map { $0.0 }, Array(repeating: DocumentNativeKind.contact.rawValue, count: 34))
        XCTAssertEqual(requests.suffix(34).map { $0.0 }, Array(repeating: DocumentNativeKind.phone.rawValue, count: 34))
        XCTAssertEqual(requests.suffix(34).compactMap { String(data: $0.1, encoding: .utf8) }, numbers)
        for number in numbers.reversed() {
            let formatted = expected[number]
            let done = expectation(description: "cached phone \(number)")
            client.formatPhone(number) { result in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(result, formatted, number)
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
        }
        XCTAssertEqual(service.requests.count, 68)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }
}
