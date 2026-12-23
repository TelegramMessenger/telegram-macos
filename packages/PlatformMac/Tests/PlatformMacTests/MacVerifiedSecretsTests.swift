import LocalAuthentication
import PlatformServices
import Security
import XCTest
@testable import PlatformMac

final class MacVerifiedSecretsTests: XCTestCase {
    private var queries: [(kind: String, query: [String: Any])] = []
    private var copied: (OSStatus, Any?) = (errSecItemNotFound, nil)
    private var updated = errSecSuccess, added = errSecSuccess, deleted = errSecSuccess

    private lazy var secrets = MacVerifiedSecrets(keychain: MacKeychain(copy: { [unowned self] in
        self.queries.append(("copy", $0))
        return self.copied
    }, add: { [unowned self] in
        self.queries.append(("add", $0))
        return self.added
    }, update: { [unowned self] query, attributes in
        self.queries.append(("update", query.merging(attributes) { $1 }))
        return self.updated
    }, delete: { [unowned self] in
        self.queries.append(("delete", $0))
        return self.deleted
    }))

    private func item(_ extra: [String: Any] = [:], protected: Bool = true) -> NSDictionary {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "s", kSecAttrAccount as String: "a"]
        if protected, #available(macOS 10.15, *) { query[kSecUseDataProtectionKeychain as String] = true }
        return query.merging(extra) { $1 } as NSDictionary
    }

    private func assertThrows<T>(_ expected: PlatformSecretsError, _ body: @autoclosure () throws -> T, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? PlatformSecretsError, expected, line: line) }
    }

    func testANewItemNeedsTheOwner() throws {
        updated = errSecItemNotFound
        try secrets.save(Data([1]), service: "s", account: "a")
        XCTAssertEqual(queries.map(\.kind), ["update", "add"])
        XCTAssertEqual(queries[0].query as NSDictionary, item([kSecValueData as String: Data([1])]))
        let access = try XCTUnwrap(queries[1].query.removeValue(forKey: kSecAttrAccessControl as String))
        XCTAssertEqual(CFGetTypeID(access as CFTypeRef), SecAccessControlGetTypeID())
        XCTAssertEqual(queries[1].query as NSDictionary, item([kSecValueData as String: Data([1])]))
    }

    func testAnExistingItemIsUpdatedInPlace() throws {
        try secrets.save(Data([1]), service: "s", account: "a")
        XCTAssertEqual(queries.map(\.kind), ["update"])
        updated = errSecUserCanceled
        assertThrows(.cancelled, try secrets.save(Data([1]), service: "s", account: "a"))
        XCTAssertEqual(queries.map(\.kind), ["update", "update"])
        updated = errSecItemNotFound
        added = errSecIO
        assertThrows(.failed, try secrets.save(Data([1]), service: "s", account: "a"))
    }

    func testOneReaderKeepsItsContext() throws {
        copied = (errSecSuccess, Data([7]))
        let reader = secrets.makeReader(reason: "open")
        XCTAssertEqual(try reader.read(service: "s", account: "a", store: .current), Data([7]))
        XCTAssertEqual(try reader.read(service: "s", account: "a", store: .legacy), Data([7]))
        let contexts = queries.map { $0.query[kSecUseAuthenticationContext as String] as? LAContext }
        let context = try XCTUnwrap(contexts[0])
        XCTAssertTrue(contexts[1] === context)
        XCTAssertEqual(context.localizedReason, "open")
        XCTAssertFalse(context.interactionNotAllowed)
        reader.stopAsking()
        XCTAssertTrue(context.interactionNotAllowed)
        let read: [String: Any] = [kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne, kSecUseAuthenticationContext as String: context]
        XCTAssertEqual(queries[0].query as NSDictionary, item(read))
        XCTAssertEqual(queries[1].query as NSDictionary, item(read, protected: false))
    }

    func testReadingWithoutAReason() throws {
        let reader = secrets.makeReader(reason: nil)
        XCTAssertNil(try reader.read(service: "s", account: "a", store: .current))
        XCTAssertNil(queries[0].query[kSecUseAuthenticationContext as String])
        copied = (errSecSuccess, nil)
        assertThrows(.failed, try reader.read(service: "s", account: "a", store: .current))
        copied = (errSecUserCanceled, nil)
        assertThrows(.cancelled, try reader.read(service: "s", account: "a", store: .current))
    }

    func testLookingUpNeverAsks() {
        for (status, expected) in [(errSecSuccess, true), (errSecInteractionNotAllowed, true), (errSecItemNotFound, false), (errSecIO, nil)] as [(OSStatus, Bool?)] {
            copied = (status, nil)
            XCTAssertEqual(secrets.contains(service: "s", account: "a", store: .current), expected)
        }
        XCTAssertTrue(queries.allSatisfy { ($0.query[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true })
        XCTAssertTrue(queries.allSatisfy { $0.query[kSecReturnData as String] == nil })
    }

    func testRemoving() throws {
        try secrets.remove(service: "s", account: "a")
        XCTAssertEqual(queries[0].query as NSDictionary, item())
        deleted = errSecItemNotFound
        XCTAssertNoThrow(try secrets.remove(service: "s", account: "a"))
        deleted = errSecIO
        assertThrows(.failed, try secrets.remove(service: "s", account: "a"))
    }
}
