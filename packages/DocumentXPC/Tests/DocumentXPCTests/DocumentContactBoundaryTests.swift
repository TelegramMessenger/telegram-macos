import XCTest
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentContactBoundaryTests: XCTestCase {
    #if VCARD_LAB && DEBUG
    func testLabParserEntryIsAfterIngressCapAndInsideCrashGuard() {
        var entries = 0
        DocumentContactLab.parserEntered = { _ in entries += 1 }
        defer { DocumentContactLab.parserEntered = nil }
        XCTAssertNil(DocumentContactParser.parse(Data(repeating: 65, count: DocumentLimits.maximumContactBytes + 1)) { _ in nil })
        XCTAssertNil(DocumentContactParser.parse(Data()) { _ in nil })
        XCTAssertEqual(entries, 0)
        let marker = DocumentMarker(DocumentLimits.makeBoard()!)!
        marker.value = DocumentLimits.boardSlotIdle
        let session = DocumentSession(sandboxed: true)
        session.testMarker = marker
        DocumentContactLab.parserEntered = { _ in
            entries += 1
            XCTAssertEqual(marker.value, DocumentLimits.boardSlotBusy)
            DocumentCrashMarker.markCurrentAsCulprit()
            XCTAssertEqual(marker.value, DocumentLimits.boardSlotCulprit)
        }
        let done = expectation(description: "guarded parser entry")
        session.parseNative(Data("invalid vcard".utf8), request: 1, kind: DocumentNativeKind.contact.rawValue, surface: nil) { _ in done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(entries, 1)
        XCTAssertEqual(marker.value, DocumentLimits.boardSlotCulprit)
    }
    #endif

    func testContactRejectsExcessiveFieldCountsAndLengths() {
        let fields = (0..<65).map { DocumentContact.Field(kind: .email, label: "work", value: "a@example.org", identifier: "email\($0)") }
        XCTAssertFalse(DocumentContact(fields: fields, organizationName: "", jobTitle: "", birthday: nil).isValid)
        XCTAssertFalse(DocumentContact(fields: [], organizationName: String(repeating: "x", count: 1025), jobTitle: "", birthday: nil).isValid)
    }

    func testContactWireRejectsUnknownKeysAndOversizedReplies() throws {
        let contact = DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: nil)
        let data = try XCTUnwrap(DocumentWire.encode(contact))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(contact)) as? [String: Any])
        object["attachment"] = "untrusted"
        XCTAssertNil(DocumentWire.decode(DocumentContact.self, data: try JSONSerialization.data(withJSONObject: object)))
        XCTAssertNil(DocumentWire.decode(DocumentContact.self, data: Data(repeating: 32, count: 262145) + data))
        XCTAssertNil(DocumentWire.decode(DocumentContact.self, data: data + Data([0])))
        for length in 0..<data.count {
            XCTAssertNil(DocumentWire.decode(DocumentContact.self, data: data.prefix(length)))
        }
    }

    func testNativeContactRejectsTooManyFields() {
        let emails = (0..<65).map { "EMAIL;TYPE=HOME:a\($0)@example.org\r\n" }.joined()
        let data = Data(("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\n" + emails + "END:VCARD\r\n").utf8)
        XCTAssertNil(DocumentNativeParser.parseContact(data))
    }

    func testNativeNamesAndTypedReplyRoundTrip() throws {
        let data = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;Jane;Dr.;Jr.\r\nFN:Dr. Alice Jane Example Jr.\r\nTEL;TYPE=CELL:+14155552671\r\nEMAIL;TYPE=HOME:alice@example.org\r\nURL;TYPE=HOME:https://example.org\r\nORG:Example\r\nEND:VCARD\r\n".utf8)
        let contact = try XCTUnwrap(DocumentNativeParser.parseContact(data))
        let reply = try XCTUnwrap(DocumentWire.encode(contact))
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentContact.self, data: reply))
        XCTAssertEqual(decoded.givenName, "Alice")
        XCTAssertEqual(decoded.familyName, "Example")
        XCTAssertEqual(decoded.middleName, "Jane")
        XCTAssertEqual(decoded.namePrefix, "Dr.")
        XCTAssertEqual(decoded.nameSuffix, "Jr.")
        XCTAssertEqual(decoded.organizationName, "Example")
        XCTAssertEqual(decoded.fields.map(\.kind), [.phone, .email, .url])
        XCTAssertEqual(decoded.fields.map(\.value), contact.fields.map(\.value))
        XCTAssertLessThan(reply.count, DocumentContactLimits.maximumReplyBytes)
    }

    func testWireRejectsInvalidFlagsKindsCountsAndLengthsBeforeAllocation() throws {
        let contact = DocumentContact(fields: [.init(kind: .email, label: nil, value: "email", identifier: "email")], organizationName: "", jobTitle: "", birthday: nil)
        let data = try XCTUnwrap(DocumentWire.encode(contact))
        for offset in [8, 36, 40, 44, 48, 52] {
            var forged = data
            forged.replaceSubrange(offset..<offset + 4, with: [255, 255, 255, 255])
            XCTAssertNil(DocumentWire.decode(DocumentContact.self, data: forged), "Offset \(offset)")
        }
    }

    func testContactEnforcesAggregateAndPerKindLimits() {
        let emails = (0..<17).map { DocumentContact.Field(kind: .email, label: nil, value: "email", identifier: "e\($0)") }
        XCTAssertFalse(DocumentContact(fields: emails, organizationName: "", jobTitle: "", birthday: nil).isValid)
        XCTAssertTrue(DocumentContact(fields: Array(emails.prefix(16)), organizationName: "", jobTitle: "", birthday: nil).isValid)
        let full = (0..<16).map { DocumentContact.Field(kind: .email, label: "work", value: String(repeating: "x", count: 2048), identifier: "e\($0)") }
        XCTAssertFalse(DocumentContact(fields: full, organizationName: "", jobTitle: "", birthday: nil).isValid)
        XCTAssertFalse(DocumentContact(fields: [emails[0], emails[0]], organizationName: "", jobTitle: "", birthday: nil).isValid)
        XCTAssertFalse(DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: nil, givenName: String(repeating: "😀", count: 513)).isValid)
    }

    func testContactRejectsIdentifiersReservedForFixedRows() {
        for identifier in ["job_company", "job_title", "birthday"] {
            let field = DocumentContact.Field(kind: .email, label: nil, value: "email", identifier: identifier)
            XCTAssertFalse(DocumentContact(fields: [field], organizationName: "Example", jobTitle: "Engineer", birthday: DateComponents(year: 1990, month: 1, day: 2)).isValid)
        }
    }

    func testDecodedContactCannotSupplyItsOwnValidationResult() throws {
        let contact = DocumentContact(fields: [], organizationName: "", jobTitle: "", birthday: nil, givenName: String(repeating: "x", count: 1025))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(contact)) as? [String: Any])
        object["isValid"] = true
        let decoded = try JSONDecoder().decode(DocumentContact.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(decoded.isValid)
    }

    func testContactCapsDataAndCardCountsBeforeFieldConversion() {
        var formats = 0
        let data = Data(repeating: 65, count: DocumentLimits.maximumContactBytes + 1)
        XCTAssertNil(DocumentContactParser.parse(data) { _ in formats += 1; return nil })
        let card = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Example;Alice;;;\r\nFN:Alice Example\r\nTEL;TYPE=CELL:+14155552671\r\nEND:VCARD\r\n"
        XCTAssertNil(DocumentContactParser.parse(Data(String(repeating: card, count: 17).utf8)) { _ in formats += 1; return nil })
        XCTAssertEqual(formats, 0)
        XCTAssertNil(DocumentNativeParser.parseContact(Data()))
    }

    func testContactCacheBoundsExpiryValidationAndConcurrency() {
        let contact = DocumentContact(fields: [], organizationName: "Example", jobTitle: "", birthday: nil, givenName: "Alice")
        let cache = DocumentContactCache(capacity: 2, maximumBytes: 3, lifetime: 10)
        let first = Data([1]), second = Data([2]), third = Data([3, 3])
        cache.store(contact, for: first, now: 0)
        cache.store(contact, for: second, now: 1)
        XCTAssertNotNil(cache.value(for: first, now: 2))
        cache.store(contact, for: third, now: 3)
        XCTAssertNil(cache.value(for: second, now: 3))
        XCTAssertNotNil(cache.value(for: first, now: 3))
        XCTAssertNotNil(cache.value(for: third, now: 3))
        XCTAssertNil(cache.value(for: third, now: 13))
        XCTAssertNil(cache.value(for: first, now: 13))

        let strict = DocumentContactCache(capacity: 1)
        strict.store(DocumentContact(fields: [], organizationName: String(repeating: "x", count: 1025), jobTitle: "", birthday: nil), for: first)
        strict.store(nil, for: first)
        XCTAssertNil(strict.value(for: first))
        strict.store(contact, for: first)
        for data in [Data(), Data(repeating: 65, count: DocumentLimits.maximumContactBytes + 1)] {
            strict.store(contact, for: data)
            XCTAssertNil(strict.value(for: data))
        }
        XCTAssertNotNil(strict.value(for: first))

        let accounting = DocumentContactCache(capacity: 2, maximumBytes: 2)
        for _ in 0..<10 { accounting.store(contact, for: first) }
        accounting.store(contact, for: second)
        XCTAssertEqual(accounting.value(for: first)?.givenName, "Alice")
        XCTAssertEqual(accounting.value(for: second)?.givenName, "Alice")
        XCTAssertNil(accounting.value(for: Data([3])))

        let concurrent = DocumentContactCache()
        DispatchQueue.concurrentPerform(iterations: 128) { index in
            let data = Data([UInt8(index % 8)])
            concurrent.store(contact, for: data)
            XCTAssertEqual(concurrent.value(for: data)?.givenName, "Alice")
        }
    }

    func testPhoneFormatterCachesWithinInputOutputAndAggregateBounds() {
        var calls = 0
        let cached = DocumentContactPhoneFormatter { calls += 1; return "+" + $0 }
        for _ in 0..<50 { XCTAssertEqual(cached.format("14155552671")?.formatted, "+14155552671") }
        XCTAssertEqual(calls, 1)

        var rejected = 0
        let bounded = DocumentContactPhoneFormatter { _ in rejected += 1; return String(repeating: "x", count: 4097) }
        XCTAssertNil(bounded.format(String(repeating: "😀", count: 2049)))
        XCTAssertEqual(rejected, 0)
        XCTAssertNil(bounded.format("1"))
        XCTAssertNil(bounded.format("1"))
        XCTAssertEqual(rejected, 2)

        var evicted = 0
        let small = DocumentContactPhoneFormatter(capacity: 2, maximumUnits: 4) { evicted += 1; return $0 }
        for input in ["1", "2", "1"] { XCTAssertNotNil(small.format(input)) }
        XCTAssertEqual(evicted, 2)
        for input in ["3", "2"] { XCTAssertNotNil(small.format(input)) }
        XCTAssertEqual(evicted, 4)
        for _ in 0..<2 { XCTAssertNotNil(small.format("12345")) }
        XCTAssertEqual(evicted, 6)
    }
}
