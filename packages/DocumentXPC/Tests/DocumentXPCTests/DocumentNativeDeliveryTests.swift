import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC

private final class NativeDeliveryService: NSObject, DocumentServiceXPC {
    var response: Data?
    var receive: ((Data, @escaping (Data?) -> Void) -> Void)?
    private(set) var requests = 0
    private(set) var prewarms = 0

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) { prewarms += 1; reply(false) }
    func attachBoard(_ board: IOSurface) {}
    func cancel(_ request: Int64) {}
    func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        requests += 1
        if let receive { receive(data, reply) }
        else { reply(response) }
    }

    final class Connection: NSXPCConnection {
        let service: NativeDeliveryService
        init(_ service: NativeDeliveryService) { self.service = service; super.init() }
        override func resume() {}
        override func invalidate() { invalidationHandler?() }
        override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { service }
    }
}

final class DocumentNativeDeliveryTests: XCTestCase {
    func testOpeningDuringPrefetchSharesThePendingNativeParse() throws {
        let service = NativeDeliveryService()
        let client = try client(service)
        let entered = expectation(description: "prefetch entered")
        let prepared = expectation(description: "prefetch delivered")
        let opened = expectation(description: "modal delivered")
        let response = DocumentWire.encode(DocumentContact(fields: [], organizationName: "Example", jobTitle: "", birthday: nil, givenName: "Alice"))
        var finish: ((Data?) -> Void)?
        service.receive = { _, reply in
            if finish == nil { finish = reply; entered.fulfill() }
            else { reply(response) }
        }
        client.parseContact(vCard: "pending card") { value in
            XCTAssertEqual(value?.givenName, "Alice")
            prepared.fulfill()
        }
        wait(for: [entered], timeout: 2)
        client.parseContact(vCard: "pending card") { value in
            XCTAssertEqual(value?.givenName, "Alice")
            opened.fulfill()
        }
        finish?(response)
        wait(for: [prepared, opened], timeout: 2)
        XCTAssertEqual(service.requests, 1, "Opening during prefetch must reuse its native parse")
    }

    func testContactWarmLeaseConnectsWithoutPDFOrVisionWorkAndStillParses() throws {
        let service = NativeDeliveryService()
        let connected = expectation(description: "sandbox ready")
        let reconnected = expectation(description: "sandbox recovered")
        var confirmations = 0
        var connection: NativeDeliveryService.Connection?
        let client = DocumentClient(trace: { stage, _ in
            if stage == .sandboxConfirmed {
                confirmations += 1
                if confirmations == 1 { connected.fulfill() }
                if confirmations == 2 { reconnected.fulfill() }
            }
        }) { let value = NativeDeliveryService.Connection(service); connection = value; return value }
        #if DEBUG
        client.requiresBoard = false
        #else
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        client.keepaliveInterval = 0.01
        client.warmRetryInterval = 0.01
        client.backoff = 0
        let lease = client.keepWarm(prewarm: false)
        wait(for: [connected], timeout: 2)
        service.response = DocumentWire.encode(DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: nil))
        let done = expectation(description: "contact")
        client.parseContact(vCard: "card") { value in XCTAssertNotNil(value); done.fulfill() }
        wait(for: [done], timeout: 2)
        connection?.invalidationHandler?()
        wait(for: [reconnected], timeout: 2)
        let alive = expectation(description: "keepalive")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { alive.fulfill() }
        wait(for: [alive], timeout: 2)
        lease.cancel()
        XCTAssertEqual(service.prewarms, 0)
        XCTAssertEqual(service.requests, 1)
    }

    func testCancelledCachedContactDoesNotDeliverOrDispatch() throws {
        let service = NativeDeliveryService()
        let client = try client(service)
        service.response = DocumentWire.encode(DocumentContact(fields: [], organizationName: "Example", jobTitle: "", birthday: nil))
        let seeded = expectation(description: "cached contact")
        let cancelled = expectation(description: "cancelled cached callback")
        cancelled.isInverted = true
        client.parseContact(vCard: "same contact") { value in
            XCTAssertNotNil(value)
            let token = client.parseContact(vCard: "same contact") { _ in cancelled.fulfill() }
            token.cancel()
            seeded.fulfill()
        }
        wait(for: [seeded, cancelled], timeout: 0.2)
        XCTAssertEqual(service.requests, 1)
    }

    func testUnavailableContactIsNotCachedAndCanRecover() throws {
        let service = NativeDeliveryService()
        let client = try client(service)
        let failed = expectation(description: "unavailable contact")
        client.parseContact(vCard: "unavailable contact") { value in XCTAssertNil(value); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        service.response = DocumentWire.encode(DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: nil, givenName: "Recovered"))
        let recovered = expectation(description: "contact recovered")
        client.parseContact(vCard: "unavailable contact") { value in
            XCTAssertEqual(value?.givenName, "Recovered")
            recovered.fulfill()
        }
        wait(for: [recovered], timeout: 2)
        XCTAssertEqual(service.requests, 2)
    }

    func testValidatedContactReopeningDoesNotDispatchOrDecodeAgain() throws {
        let service = NativeDeliveryService()
        let client = try client(service)
        service.response = DocumentWire.encode(DocumentContact(fields: [], organizationName: "Example", jobTitle: "", birthday: nil, givenName: "Alice"))
        for _ in 0..<2 {
            let done = expectation(description: "validated contact")
            client.parseContact(vCard: "same contact") { value in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(value?.givenName, "Alice")
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
            service.response = nil
        }
        XCTAssertEqual(service.requests, 1)
    }

    func testContactSandboxConfirmationDoesNotDependOnPDFOrVisionPrewarm() throws {
        let service = NativeDeliveryService()
        let confirmed = expectation(description: "sandbox handshake")
        confirmed.assertForOverFulfill = true
        let client = DocumentClient(trace: { stage, _ in
            if stage == .sandboxConfirmed { confirmed.fulfill() }
        }) { NativeDeliveryService.Connection(service) }
        #if DEBUG
        client.requiresBoard = false
        #else
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        let warmup = expectation(description: "unrelated parser unavailable")
        client.prewarm { ready in
            XCTAssertFalse(ready)
            warmup.fulfill()
        }
        wait(for: [confirmed, warmup], timeout: 2)
        service.response = DocumentWire.encode(DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: nil, givenName: "Alice"))
        let parsed = expectation(description: "contact still available")
        client.parseContact(data: Data([1])) { value in
            XCTAssertEqual(value?.givenName, "Alice")
            parsed.fulfill()
        }
        wait(for: [parsed], timeout: 2)
        XCTAssertEqual(service.requests, 1)
    }

    func testOversizedContactIsRejectedBeforeSendingToService() throws {
        let service = NativeDeliveryService()
        let client = try client(service)
        let done = expectation(description: "contact ingress cap")
        client.parseContact(data: Data(repeating: 65, count: 262145)) { value in
            XCTAssertNil(value)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(service.requests, 0)
    }

    func testOversizedUTF8ContactStringIsRejectedBeforeTransport() throws {
        let service = NativeDeliveryService()
        let client = try client(service)
        let done = expectation(description: "UTF8 ingress cap")
        client.parseContact(vCard: String(repeating: "😀", count: 65537)) { value in
            XCTAssertNil(value)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(service.requests, 0)
    }

    func testContactReplyCapPrecedesTypedDecode() throws {
        let service = NativeDeliveryService()
        let client = try client(service)
        service.response = Data(repeating: 32, count: DocumentContactLimits.maximumReplyBytes + 1)
        var decoded = false
        let done = expectation(description: "reply cap")
        client.parseNative(data: Data([1]), kind: DocumentNativeKind.contact.rawValue, validate: { _ in decoded = true; return true }) { value in
            XCTAssertNil(value)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertFalse(decoded)
    }

    func testContactServiceLossReturnsNilOnceAndUnrelatedContactRecovers() throws {
        let service = NativeDeliveryService()
        let connection = NativeDeliveryService.Connection(service)
        let client = DocumentClient { connection }
        #if DEBUG
        client.requiresBoard = false
        #else
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        client.backoff = 0
        service.receive = { _, _ in connection.interruptionHandler?() }
        let failed = expectation(description: "service loss")
        failed.assertForOverFulfill = true
        client.parseContact(data: Data([1])) { value in
            XCTAssertNil(value)
            failed.fulfill()
        }
        wait(for: [failed], timeout: 2)
        service.receive = nil
        service.response = DocumentWire.encode(DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: nil, givenName: "Recovered"))
        let recovered = expectation(description: "next contact")
        client.parseContact(data: Data([2])) { value in
            XCTAssertEqual(value?.givenName, "Recovered")
            recovered.fulfill()
        }
        wait(for: [recovered], timeout: 2)
        XCTAssertEqual(service.requests, 2)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    private func client(_ service: NativeDeliveryService) throws -> DocumentClient {
        let client = DocumentClient { NativeDeliveryService.Connection(service) }
        #if DEBUG
        client.requiresBoard = false
        #else
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        return client
    }

    func testNativeContactDecodesAndValidatesOnlyOnceBeforeDelivery() throws {
        let service = NativeDeliveryService()
        let client = try client(service)
        let contact = DocumentContact(fields: [.init(kind: .email, label: "work", value: "test@example.org", identifier: "email")], organizationName: "Telegram", jobTitle: "Developer", birthday: DateComponents(year: 1990, month: 1, day: 2))
        service.response = try XCTUnwrap(DocumentWire.encode(contact))
        var decodes = 0
        let done = expectation(description: "typed contact")
        client.parseNativeValue(data: Data("vcard".utf8), kind: .contact, decode: { data -> DocumentContact? in
            XCTAssertFalse(Thread.isMainThread)
            decodes += 1
            guard let result = DocumentWire.decode(DocumentContact.self, data: data), result.isValid else { return nil }
            return result
        }) { result in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(result?.fields.first?.value, "test@example.org")
            XCTAssertEqual(result?.birthday, contact.birthday)
            XCTAssertEqual(decodes, 1)
            XCTAssertEqual(client.admittedRequestCount, 0)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(service.requests, 1)
    }

    func testRejectedNativeReplyRemainsTerminalAndUnrelatedInputRecovers() throws {
        let service = NativeDeliveryService()
        let client = try client(service)
        service.receive = { data, reply in
            reply(DocumentWire.encode(DocumentPhone(formatted: data == Data([1]) ? String(repeating: "x", count: 4097) : "+1 202-555-0123")))
        }
        var decodes = 0
        for input in [UInt8(1), 1, 2] {
            let done = expectation(description: "typed phone")
            client.parseNativeValue(data: Data([input]), kind: .phone, decode: { data -> DocumentPhone? in
                decodes += 1
                guard let result = DocumentWire.decode(DocumentPhone.self, data: data), result.isValid else { return nil }
                return result
            }) { result in
                XCTAssertEqual(result?.formatted, input == 2 ? "+1 202-555-0123" : nil)
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
        }
        XCTAssertEqual(service.requests, 2)
        XCTAssertEqual(decodes, 2)
        XCTAssertEqual(client.admittedRequestCount, 0)
    }

    func testCancelledNativeReplySuppressesDeliveryAndNextRequestRecovers() throws {
        let service = NativeDeliveryService()
        let client = try client(service)
        let started = expectation(description: "request started")
        var pending: ((Data?) -> Void)?
        service.receive = { _, reply in pending = reply; started.fulfill() }
        let cancelled = expectation(description: "cancelled callback")
        cancelled.isInverted = true
        let token = client.parseNativeValue(data: Data([1]), kind: .phone, decode: { data -> DocumentPhone? in
            guard let result = DocumentWire.decode(DocumentPhone.self, data: data), result.isValid else { return nil }
            return result
        }) { _ in cancelled.fulfill() }
        wait(for: [started], timeout: 2)
        token.cancel()
        pending?(DocumentWire.encode(DocumentPhone(formatted: "cancelled")))
        wait(for: [cancelled], timeout: 0.1)
        service.receive = nil
        service.response = DocumentWire.encode(DocumentPhone(formatted: "recovered"))
        let recovered = expectation(description: "recovery")
        client.formatPhone("12025550123") { result in
            XCTAssertEqual(result, "recovered")
            recovered.fulfill()
        }
        wait(for: [recovered], timeout: 2)
        XCTAssertEqual(client.cachedPhone("12025550123"), "recovered")
        XCTAssertEqual(client.admittedRequestCount, 0)
    }
}
