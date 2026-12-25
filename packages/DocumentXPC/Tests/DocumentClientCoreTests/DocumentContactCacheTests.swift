import DocumentRecords
import XCTest
@testable import DocumentClientCore

final class DocumentContactCacheTests: XCTestCase {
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
}
