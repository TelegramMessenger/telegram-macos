import PlatformLinux
import PlatformServices
import XCTest

final class SecretServiceSecretsTests: XCTestCase {
    private struct Stored {
        var attributes: [String: String]
        var secret: Data
        var isLocked = false
    }

    private enum Refusal: Error {
        case closedSession
    }

    private final class FakeBus: SecretServiceBus {
        var stored: [String: Stored] = [:]
        var collection: String? = "/collection/login"
        var collectionIsLocked = false
        var session = 0
        var sessionIsClosed = false
        var asksUser = false
        var userAgrees = true
        var pending: [String: () -> Void] = [:]
        var prompts = 0
        var created = 0

        private func step(_ action: @escaping () -> Void) -> SecretServiceStep {
            guard asksUser else {
                action()
                return .done("/")
            }
            prompts += 1
            pending["/prompt/\(prompts)"] = action
            return .prompt("/prompt/\(prompts)")
        }

        private func check(_ given: String) throws {
            guard !sessionIsClosed, given == "/session/\(session)" else { throw Refusal.closedSession }
        }

        func openSession() throws -> String {
            session += 1
            sessionIsClosed = false
            return "/session/\(session)"
        }

        func defaultCollection() throws -> String? { collection }
        func isLocked(collection: String) throws -> Bool { collectionIsLocked }

        func search(attributes: [String: String]) throws -> [SecretServiceItem] {
            stored.filter { item in attributes.allSatisfy { item.value.attributes[$0.key] == $0.value } }
                .map { SecretServiceItem(path: $0.key, isLocked: $0.value.isLocked) }
        }

        func attributes(item: String) throws -> [String: String] { stored[item]?.attributes ?? [:] }

        func secret(item: String, session: String) throws -> Data {
            try check(session)
            let found = try XCTUnwrap(stored[item])
            XCTAssertFalse(found.isLocked)
            return found.secret
        }

        func setSecret(_ secret: Data, item: String, session: String) throws {
            try check(session)
            XCTAssertEqual(stored[item]?.isLocked, false)
            stored[item]?.secret = secret
        }

        func create(collection: String, label: String, attributes: [String: String], secret: Data, session: String) throws -> SecretServiceStep {
            try check(session)
            XCTAssertFalse(collectionIsLocked)
            created += 1
            let path = "\(collection)/\(created)"
            return step { self.stored[path] = Stored(attributes: attributes, secret: secret) }
        }

        func unlock(_ objects: [String]) throws -> SecretServiceStep {
            step {
                for object in objects {
                    self.stored[object]?.isLocked = false
                    if object == self.collection { self.collectionIsLocked = false }
                }
            }
        }

        func delete(item: String) throws -> SecretServiceStep {
            XCTAssertEqual(stored[item]?.isLocked, false)
            return step { self.stored[item] = nil }
        }

        func complete(prompt: String) throws -> Bool {
            let action = try XCTUnwrap(pending.removeValue(forKey: prompt))
            if userAgrees { action() }
            return userAgrees
        }
    }

    private let bus = FakeBus()
    private lazy var secrets = SecretServiceSecrets(bus: bus)

    private func assertThrows<T>(_ expected: PlatformSecretsError, _ body: @autoclosure () throws -> T, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? PlatformSecretsError, expected, line: line) }
    }

    func testASecretIsAddedReadReplacedAndRemoved() throws {
        XCTAssertNil(try secrets.read(service: "s", account: "a"))
        XCTAssertFalse(try secrets.replace(Data([9]), service: "s", account: "a"))
        try secrets.add(Data([1]), service: "s", account: "a")
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
        XCTAssertTrue(try secrets.replace(Data([2]), service: "s", account: "a"))
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([2]))
        try secrets.remove(service: "s", account: "a")
        XCTAssertNil(try secrets.read(service: "s", account: "a"))
        XCTAssertNoThrow(try secrets.remove(service: "s", account: "a"))
    }

    func testAnExistingSecretIsNeverOverwrittenByAdd() throws {
        try secrets.add(Data([1]), service: "s", account: "a")
        assertThrows(.duplicate, try secrets.add(Data([2]), service: "s", account: "a"))
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
    }

    func testAccountsBelongToOneServiceAndToTelegram() throws {
        try secrets.add(Data([1]), service: "s", account: "b")
        try secrets.add(Data([1]), service: "s", account: "a")
        try secrets.add(Data([1]), service: "other", account: "c")
        bus.stored["/foreign"] = Stored(attributes: ["service": "s", "account": "d", "xdg:schema": "org.example"], secret: Data())
        XCTAssertEqual(try secrets.accounts(service: "s"), ["a", "b"])
        XCTAssertEqual(try secrets.accounts(service: "none"), [])
    }

    func testLockedItemsAndCollectionsAreUnlockedFirst() throws {
        bus.collectionIsLocked = true
        bus.asksUser = true
        try secrets.add(Data([1]), service: "s", account: "a")
        XCTAssertEqual(bus.prompts, 2)
        bus.stored["/collection/login/1"]?.isLocked = true
        XCTAssertEqual(try secrets.accounts(service: "s"), ["a"])
        XCTAssertEqual(bus.prompts, 2)
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
        XCTAssertEqual(bus.prompts, 3)
        bus.stored["/collection/login/1"]?.isLocked = true
        try secrets.remove(service: "s", account: "a")
        XCTAssertTrue(bus.stored.isEmpty)
    }

    func testADismissedPromptChangesNothing() throws {
        bus.asksUser = true
        bus.userAgrees = false
        assertThrows(.cancelled, try secrets.add(Data([1]), service: "s", account: "a"))
        XCTAssertTrue(bus.stored.isEmpty)
        XCTAssertEqual(bus.created, 1)
        bus.stored["/kept"] = Stored(attributes: ["service": "s", "account": "a", "xdg:schema": SecretServiceSecrets.schema], secret: Data([7]), isLocked: true)
        assertThrows(.cancelled, try secrets.read(service: "s", account: "a"))
        assertThrows(.cancelled, try secrets.remove(service: "s", account: "a"))
        XCTAssertEqual(bus.stored["/kept"]?.secret, Data([7]))
    }

    func testARestartedServiceGetsANewSession() throws {
        try secrets.add(Data([1]), service: "s", account: "a")
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
        XCTAssertEqual(bus.session, 1)
        bus.sessionIsClosed = true
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
        XCTAssertEqual(bus.session, 2)
    }

    func testWithoutADefaultCollectionNothingIsStored() {
        bus.collection = nil
        assertThrows(.unavailable, try secrets.add(Data([1]), service: "s", account: "a"))
        XCTAssertTrue(bus.stored.isEmpty)
    }
}
