import XCTest
@testable import DocumentXPC

final class DocumentContactCacheTests: XCTestCase {
    private let contact = DocumentContact(fields: [], organizationName: "Example", jobTitle: "", birthday: nil, givenName: "Alice")

    func testCacheExpiresAndBoundsRecordsByCountAndInputBytes() {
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
    }

    func testCacheRejectsUnvalidatedRecordsAndOversizedOrEmptyInputs() {
        let cache = DocumentContactCache(capacity: 1)
        let key = Data([1])
        let invalid = DocumentContact(fields: [], organizationName: String(repeating: "x", count: 1025), jobTitle: "", birthday: nil)
        cache.store(invalid, for: key)
        cache.store(nil, for: key)
        XCTAssertNil(cache.value(for: key))
        cache.store(contact, for: key)
        for data in [Data(), Data(repeating: 65, count: DocumentLimits.maximumContactBytes + 1)] {
            cache.store(contact, for: data)
            XCTAssertNil(cache.value(for: data))
        }
        XCTAssertNotNil(cache.value(for: key))
    }

    func testCacheDistinguishesPayloadsAndReplacingDoesNotInflateAccounting() {
        let cache = DocumentContactCache(capacity: 2, maximumBytes: 2)
        let first = Data([1]), second = Data([2])
        for _ in 0..<10 { cache.store(contact, for: first) }
        cache.store(contact, for: second)
        XCTAssertEqual(cache.value(for: first)?.givenName, "Alice")
        XCTAssertEqual(cache.value(for: second)?.givenName, "Alice")
        XCTAssertNil(cache.value(for: Data([3])))
    }

    func testConcurrentReadersAndWritersKeepValidatedRecords() {
        let cache = DocumentContactCache()
        DispatchQueue.concurrentPerform(iterations: 128) { index in
            let data = Data([UInt8(index % 8)])
            cache.store(contact, for: data)
            XCTAssertEqual(cache.value(for: data)?.givenName, "Alice")
        }
    }
}
