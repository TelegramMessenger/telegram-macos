import PlatformServices
import Security
import XCTest
@testable import PlatformMac

final class MacSecretsTests: XCTestCase {
    private var queries: [(kind: String, query: [String: Any])] = []
    private var copied: (OSStatus, Any?) = (errSecItemNotFound, nil)
    private var status = errSecSuccess

    private lazy var secrets = MacSecrets(keychain: MacKeychain(copy: { [unowned self] in
        self.queries.append(("copy", $0))
        return self.copied
    }, add: { [unowned self] in
        self.queries.append(("add", $0))
        return self.status
    }, update: { [unowned self] query, attributes in
        self.queries.append(("update", query.merging(attributes) { $1 }))
        return self.status
    }, delete: { [unowned self] in
        self.queries.append(("delete", $0))
        return self.status
    }))

    private func assertThrows<T>(_ expected: PlatformSecretsError, _ body: @autoclosure () throws -> T, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? PlatformSecretsError, expected, line: line) }
    }

    func testStoredItemsKeepTheirShape() throws {
        try secrets.add(Data([1]), service: "s", account: "a")
        let expected: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "s", kSecAttrAccount as String: "a",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, kSecValueData as String: Data([1])
        ]
        XCTAssertEqual(queries.map(\.kind), ["add"])
        XCTAssertEqual(queries[0].query as NSDictionary, expected as NSDictionary)
    }

    func testReplacingNeedsAnExistingItem() throws {
        XCTAssertFalse(try secrets.replace(Data([1]), service: "s", account: "a"))
        XCTAssertEqual(queries.map(\.kind), ["copy"])
        copied = (errSecSuccess, nil)
        XCTAssertTrue(try secrets.replace(Data([1]), service: "s", account: "a"))
        XCTAssertEqual(queries.map(\.kind), ["copy", "copy", "update"])
        XCTAssertEqual(queries[2].query[kSecValueData as String] as? Data, Data([1]))
        copied = (errSecInteractionNotAllowed, nil)
        assertThrows(.failed, try secrets.replace(Data([1]), service: "s", account: "a"))
    }

    func testReadingAndListing() throws {
        XCTAssertNil(try secrets.read(service: "s", account: "a"))
        XCTAssertEqual(try secrets.accounts(service: "s"), [])
        copied = (errSecSuccess, Data([7]))
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([7]))
        copied = (errSecSuccess, [[kSecAttrAccount as String: "a"], [kSecAttrAccount as String: "b"]])
        XCTAssertEqual(try secrets.accounts(service: "s"), ["a", "b"])
        copied = (errSecSuccess, [[kSecAttrService as String: "s"]])
        assertThrows(.failed, try secrets.accounts(service: "s"))
    }

    func testKeychainErrors() {
        status = errSecDuplicateItem
        assertThrows(.duplicate, try secrets.add(Data(), service: "s", account: "a"))
        status = errSecUserCanceled
        assertThrows(.cancelled, try secrets.remove(service: "s", account: "a"))
        status = errSecItemNotFound
        XCTAssertNoThrow(try secrets.remove(service: "s", account: "a"))
    }

    func testServicesAreListedByPrefix() throws {
        XCTAssertEqual(try secrets.services(prefix: "w."), [])
        copied = (errSecSuccess, [[kSecAttrService as String: "w.b"], [kSecAttrService as String: "w.a"], [kSecAttrService as String: "w.b"], [kSecAttrService as String: "wx.a"], [kSecAttrAccount as String: "a"]])
        XCTAssertEqual(try secrets.services(prefix: "w."), ["w.a", "w.b"])
        let expected: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true]
        XCTAssertEqual(queries[1].query as NSDictionary, expected as NSDictionary)
        copied = (errSecInteractionNotAllowed, nil)
        assertThrows(.failed, try secrets.services(prefix: "w."))
        copied = (errSecSuccess, nil)
        assertThrows(.failed, try secrets.services(prefix: "w."))
    }

    func testAFailureInTheMiddleOfARemovalIsAnError() {
        copied = (errSecSuccess, [[kSecAttrService as String: "w.a", kSecAttrAccount as String: "a"]])
        status = errSecInteractionNotAllowed
        assertThrows(.failed, try secrets.removeAll(servicePrefix: "w."))
        status = errSecSuccess
        assertThrows(.failed, try secrets.removeAll(servicePrefix: "w."))
        XCTAssertEqual(queries.map(\.kind), ["copy", "copy", "delete", "copy", "copy", "delete", "copy"])
    }
}
