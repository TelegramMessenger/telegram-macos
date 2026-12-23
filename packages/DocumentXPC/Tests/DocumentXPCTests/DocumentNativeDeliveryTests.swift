import XCTest
import Foundation
import IOSurface
@testable import DocumentXPC

private final class NativeDeliveryService: FakeDocumentService {
    var response: Data?
    var receive: ((Data, @escaping (Data?) -> Void) -> Void)?
    private(set) var requests = 0, prewarms = 0

    @objc func prewarm(_ recognition: Bool, reply: @escaping (Bool) -> Void) { prewarms += 1; reply(false) }
    override func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) {
        XCTAssertFalse(Thread.isMainThread)
        XCTAssertNil(surface)
        requests += 1
        if let receive { receive(data, reply) } else { reply(response) }
    }
}

final class DocumentNativeDeliveryTests: XCTestCase {
    private func sampleContact(_ givenName: String = "", organizationName: String = "") -> Data? {
        DocumentWire.encode(DocumentContact(fields: [], organizationName: organizationName, jobTitle: "", birthday: nil, givenName: givenName))
    }

    private func decodePhone(_ data: Data) -> DocumentPhone? {
        guard let result = DocumentWire.decode(DocumentPhone.self, data: data), result.isValid else { return nil }
        return result
    }

    func testContactPrefetchCachingCancellationRecoveryAndOversizedRejection() throws {
        let prefetchSvc = NativeDeliveryService()
        let prefetchClient = try makeTestClient(service: prefetchSvc)
        let entered = expectation(description: "prefetch entered"), prepared = expectation(description: "prefetch"), opened = expectation(description: "modal")
        let alice = sampleContact("Alice", organizationName: "Example")
        var finish: ((Data?) -> Void)?
        prefetchSvc.receive = { _, reply in if finish == nil { finish = reply; entered.fulfill() } else { reply(alice) } }
        prefetchClient.parseContact(vCard: "pending card") { XCTAssertEqual($0?.givenName, "Alice"); prepared.fulfill() }
        wait(for: [entered], timeout: 2)
        prefetchClient.parseContact(vCard: "pending card") { XCTAssertEqual($0?.givenName, "Alice"); opened.fulfill() }
        finish?(alice)
        wait(for: [prepared, opened], timeout: 2)
        XCTAssertEqual(prefetchSvc.requests, 1)

        let cacheSvc = NativeDeliveryService()
        let cacheClient = try makeTestClient(service: cacheSvc)
        cacheSvc.response = alice
        for _ in 0 ..< 2 {
            let value: DocumentContact? = awaitCallback { done in cacheClient.parseContact(vCard: "same contact") { XCTAssertFalse(Thread.isMainThread); done($0) } }
            XCTAssertEqual(value?.givenName, "Alice")
            cacheSvc.response = nil
        }
        XCTAssertEqual(cacheSvc.requests, 1)

        let cancelSvc = NativeDeliveryService()
        let cancelClient = try makeTestClient(service: cancelSvc)
        cancelSvc.response = sampleContact(organizationName: "Example")
        let seeded = expectation(description: "cached"), cancelled = expectation(description: "cancelled")
        cancelled.isInverted = true
        cancelClient.parseContact(vCard: "same contact") { value in
            XCTAssertNotNil(value)
            cancelClient.parseContact(vCard: "same contact") { _ in cancelled.fulfill() }.cancel()
            seeded.fulfill()
        }
        wait(for: [seeded, cancelled], timeout: 0.2)
        XCTAssertEqual(cancelSvc.requests, 1)

        let retrySvc = NativeDeliveryService()
        let retryClient = try makeTestClient(service: retrySvc)
        let failed: DocumentContact? = awaitCallback { retryClient.parseContact(vCard: "unavailable", completion: $0) }
        XCTAssertNil(failed)
        retrySvc.response = sampleContact("Recovered")
        let recovered: DocumentContact? = awaitCallback { retryClient.parseContact(vCard: "unavailable", completion: $0) }
        XCTAssertEqual(recovered?.givenName, "Recovered")
        XCTAssertEqual(retrySvc.requests, 2)

        let capSvc = NativeDeliveryService()
        let capClient = try makeTestClient(service: capSvc)
        XCTAssertNil(awaitCallback { capClient.parseContact(data: Data(repeating: 65, count: 262145), completion: $0) })
        XCTAssertNil(awaitCallback { capClient.parseContact(vCard: String(repeating: "😀", count: 65537), completion: $0) })
        XCTAssertEqual(capSvc.requests, 0)
        capSvc.response = Data(repeating: 32, count: DocumentContactLimits.maximumReplyBytes + 1)
        var decoded = false
        let capped: Data? = awaitCallback { capClient.parseNative(data: Data([1]), kind: DocumentNativeKind.contact.rawValue, validate: { _ in decoded = true; return true }, completion: $0) }
        XCTAssertNil(capped)
        XCTAssertFalse(decoded)
    }

    func testContactWarmLeaseSandboxConfirmationAndServiceLossRecovery() throws {
        let leaseSvc = NativeDeliveryService()
        let connected = expectation(description: "sandbox ready"), reconnected = expectation(description: "sandbox recovered")
        var confirmations = 0
        let leaseClient = try makeTestClient(service: leaseSvc, trace: { stage, _ in
            guard stage == .sandboxConfirmed else { return }
            confirmations += 1
            if confirmations == 1 { connected.fulfill() }
            if confirmations == 2 { reconnected.fulfill() }
        })
        leaseClient.keepaliveInterval = 0.01; leaseClient.warmRetryInterval = 0.01; leaseClient.backoff = 0
        let lease = leaseClient.keepWarm(prewarm: false)
        wait(for: [connected], timeout: 2)
        leaseSvc.response = sampleContact()
        XCTAssertNotNil(awaitCallback { leaseClient.parseContact(vCard: "card", completion: $0) })
        leaseSvc.connection?.invalidationHandler?()
        wait(for: [reconnected], timeout: 2)
        awaitCallback("keepalive") { done in DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: done) }
        lease.cancel()
        XCTAssertEqual(leaseSvc.prewarms, 0)
        XCTAssertEqual(leaseSvc.requests, 1)

        let sandboxSvc = NativeDeliveryService()
        let confirmed = expectation(description: "sandbox handshake")
        confirmed.assertForOverFulfill = true
        let sandboxClient = try makeTestClient(service: sandboxSvc, trace: { stage, _ in if stage == .sandboxConfirmed { confirmed.fulfill() } })
        let warmup = expectation(description: "unrelated parser unavailable")
        sandboxClient.prewarm { XCTAssertFalse($0); warmup.fulfill() }
        wait(for: [confirmed, warmup], timeout: 2)
        sandboxSvc.response = sampleContact("Alice")
        XCTAssertEqual(awaitCallback { sandboxClient.parseContact(data: Data([1]), completion: $0) }?.givenName, "Alice")

        let lossSvc = NativeDeliveryService()
        let lossClient = try makeTestClient(service: lossSvc)
        lossClient.backoff = 0
        lossSvc.receive = { _, _ in lossSvc.connection?.interruptionHandler?() }
        let failed = expectation(description: "service loss")
        failed.assertForOverFulfill = true
        lossClient.parseContact(data: Data([1])) { XCTAssertNil($0); failed.fulfill() }
        wait(for: [failed], timeout: 2)
        lossSvc.receive = nil
        lossSvc.response = sampleContact("Recovered")
        XCTAssertEqual(awaitCallback { lossClient.parseContact(data: Data([2]), completion: $0) }?.givenName, "Recovered")
        XCTAssertEqual(lossSvc.requests, 2)
        XCTAssertEqual(lossClient.admittedRequestCount, 0)
    }

    func testTypedNativeDecodeSinglePassRejectionAndCancellation() throws {
        let decodeSvc = NativeDeliveryService()
        let decodeClient = try makeTestClient(service: decodeSvc)
        let contact = DocumentContact(fields: [.init(kind: .email, label: "work", value: "test@example.org", identifier: "email")], organizationName: "Telegram", jobTitle: "Developer", birthday: DateComponents(year: 1990, month: 1, day: 2))
        decodeSvc.response = try XCTUnwrap(DocumentWire.encode(contact))
        var decodes = 0
        let parsed: DocumentContact? = awaitCallback { done in
            decodeClient.parseNativeValue(data: Data("vcard".utf8), kind: .contact, decode: { data -> DocumentContact? in
                XCTAssertFalse(Thread.isMainThread); decodes += 1
                guard let result = DocumentWire.decode(DocumentContact.self, data: data), result.isValid else { return nil }
                return result
            }) { XCTAssertFalse(Thread.isMainThread); XCTAssertEqual(decodeClient.admittedRequestCount, 0); done($0) }
        }
        XCTAssertEqual(parsed?.fields.first?.value, "test@example.org")
        XCTAssertEqual(parsed?.birthday, contact.birthday)
        XCTAssertEqual(decodes, 1)

        let rejectSvc = NativeDeliveryService()
        let rejectClient = try makeTestClient(service: rejectSvc)
        rejectSvc.receive = { data, reply in reply(DocumentWire.encode(DocumentPhone(formatted: data == Data([1]) ? String(repeating: "x", count: 4097) : "+1 202-555-0123"))) }
        var phoneDecodes = 0
        for input in [UInt8(1), 1, 2] {
            let result: DocumentPhone? = awaitCallback { rejectClient.parseNativeValue(data: Data([input]), kind: .phone, decode: { phoneDecodes += 1; return self.decodePhone($0) }, completion: $0) }
            XCTAssertEqual(result?.formatted, input == 2 ? "+1 202-555-0123" : nil)
        }
        XCTAssertEqual(rejectSvc.requests, 2)
        XCTAssertEqual(phoneDecodes, 2)

        let cancelSvc = NativeDeliveryService()
        let cancelClient = try makeTestClient(service: cancelSvc)
        let started = expectation(description: "started")
        var pending: ((Data?) -> Void)?
        cancelSvc.receive = { _, reply in pending = reply; started.fulfill() }
        let suppressed = expectation(description: "cancelled")
        suppressed.isInverted = true
        let token = cancelClient.parseNativeValue(data: Data([1]), kind: .phone, decode: decodePhone) { _ in suppressed.fulfill() }
        wait(for: [started], timeout: 2)
        token.cancel()
        pending?(DocumentWire.encode(DocumentPhone(formatted: "cancelled")))
        wait(for: [suppressed], timeout: 0.1)
        cancelSvc.receive = nil
        cancelSvc.response = DocumentWire.encode(DocumentPhone(formatted: "recovered"))
        let recovered: DocumentPhone? = awaitCallback { cancelClient.parseNativeValue(data: Data("12025550123".utf8), kind: .phone, decode: decodePhone, completion: $0) }
        XCTAssertEqual(recovered?.formatted, "recovered")
        XCTAssertEqual(cancelClient.admittedRequestCount, 0)
    }
}
