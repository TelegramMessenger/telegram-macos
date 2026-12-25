import Foundation
import MiniAppSecurity
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import WebAppState

private final class MemorySecrets: PlatformSecrets {
    private let lock = NSLock()
    private var values: [String: [String: Data]] = [:]
    var fails = false

    private func use<Result>(_ body: (inout [String: [String: Data]]) throws -> Result) throws -> Result {
        try lock.withLock {
            if fails { throw PlatformSecretsError.failed }
            return try body(&values)
        }
    }

    func services(prefix: String) throws -> [String] { try use { $0.keys.filter { $0.hasPrefix(prefix) } } }
    func accounts(service: String) throws -> [String] { try use { Array(($0[service] ?? [:]).keys) } }
    func read(service: String, account: String) throws -> Data? { try use { $0[service]?[account] } }
    func add(_ secret: Data, service: String, account: String) throws {
        try use {
            guard $0[service]?[account] == nil else { throw PlatformSecretsError.duplicate }
            $0[service, default: [:]][account] = secret
        }
    }
    func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        try use {
            guard $0[service]?[account] != nil else { return false }
            $0[service]?[account] = secret
            return true
        }
    }
    func remove(service: String, account: String) throws { try use { $0[service]?[account] = nil } }
}

final class WebAppSecureStorageTests: XCTestCase {
    private typealias Storage = WebAppSecureStorage
    private let secrets = MemorySecrets()
    private let service = WebAppSecureStorageTransfer.service
    private let shop = personId(100), game = personId(200)

    private func account(_ uuid: String, active: Set<String>? = nil, name: String = "Ann") -> Storage.Account {
        Storage.Account(uuid: .single(uuid), activeUuids: .single(active ?? [uuid]), displayName: .single(name), secrets: secrets)
    }

    private func error<Value>(_ signal: Signal<Value, Storage.Error>) -> Storage.Error? {
        if case let .failed(error) = outcome(signal) { return error }
        return nil
    }

    private func set(_ value: String?, _ key: String, _ account: Storage.Account, bot: EnginePeer.Id? = nil) -> Storage.Error? {
        error(Storage.setValue(account: account, botId: bot ?? shop, key: key, value: value))
    }

    private func value(_ key: String, _ account: Storage.Account, bot: EnginePeer.Id? = nil) -> String? {
        if case let .value(value) = outcome(Storage.getValue(account: account, botId: bot ?? shop, key: key)) { return value }
        return nil
    }

    private func restorable(_ key: String, _ account: Storage.Account) -> [Storage.ExistingKey] {
        if case let .value(keys) = outcome(Storage.checkRestoreAvailability(account: account, botId: shop, key: key)) { return keys }
        return []
    }

    func testAStoredValueKeepsItsPlaceAndFormat() throws {
        XCTAssertNil(set("secret", "token", account("11")))
        XCTAssertEqual(try secrets.accounts(service: "TMASecureStorage"), ["WebBot100U11Key_token"])
        let data = try XCTUnwrap(secrets.read(service: "TMASecureStorage", account: "WebBot100U11Key_token"))
        let record = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(record.keys), ["timestamp", "accountName", "value"])
        XCTAssertEqual(record["accountName"] as? String, "Ann")
        XCTAssertEqual(record["value"] as? String, "secret")
    }

    func testAValueWrittenByAnEarlierVersionIsRead() throws {
        try secrets.add(Data(#"{"timestamp":1700000000,"accountName":"Ann","value":"old"}"#.utf8), service: "TMASecureStorage", account: "WebBot100U11Key_token")
        XCTAssertEqual(value("token", account("11")), "old")
        XCTAssertNil(set("new", "token", account("11")))
        XCTAssertEqual(value("token", account("11")), "new")
        XCTAssertNil(set(nil, "token", account("11")))
        XCTAssertNil(value("token", account("11")))
    }

    func testBotsAndAccountsDoNotSeeEachOther() {
        XCTAssertNil(set("a", "key", account("11")))
        XCTAssertNil(set("b", "key", account("11"), bot: game))
        XCTAssertNil(set("c", "key", account("22")))
        XCTAssertEqual(value("key", account("11")), "a")
        XCTAssertEqual(value("key", account("11"), bot: game), "b")
        XCTAssertNil(error(Storage.clearStorage(account: account("11"), botId: shop)))
        XCTAssertNil(value("key", account("11", active: ["11", "22"])))
        XCTAssertEqual(value("key", account("11"), bot: game), "b")
        XCTAssertEqual(value("key", account("22")), "c")
    }

    func testABotKeepsTenKeys() {
        for index in 0 ..< 10 { XCTAssertNil(set("v", "k\(index)", account("11"))) }
        XCTAssertEqual(set("v", "k10", account("11")), .quotaExceeded)
        XCTAssertNil(set("changed", "k3", account("11")))
        XCTAssertNil(set("v", "k10", account("11"), bot: game))
        XCTAssertNil(set(nil, "k0", account("11")))
        XCTAssertNil(set("v", "k10", account("11")))
    }

    func testKeysAndValuesHaveALimit() {
        XCTAssertEqual(set("v", String(repeating: "k", count: 1025), account("11")), .keyInvalid)
        XCTAssertEqual(set(String(repeating: "v", count: 1024 * 1024 + 1), "k", account("11")), .valueInvalid)
        XCTAssertEqual(try secrets.accounts(service: service), [])
    }

    func testValuesOfASignedOutAccountCanBeRestored() {
        XCTAssertNil(set("a", "one", account("11", name: "Ann")))
        XCTAssertNil(set("b", "two", account("11", name: "Ann")))
        let next = account("22", name: "Bob")
        XCTAssertEqual(error(Storage.getValue(account: next, botId: shop, key: "one")), .canRestore)
        XCTAssertEqual(restorable("one", next).map(\.uuid), ["11"])
        XCTAssertEqual(restorable("one", next).map(\.accountName), ["Ann"])
        XCTAssertNil(error(Storage.transferAllValues(account: next, fromUuid: "11", botId: shop)))
        XCTAssertEqual(value("one", next), "a")
        XCTAssertEqual(value("two", next), "b")
        XCTAssertEqual(try secrets.accounts(service: service).sorted(), ["WebBot100U22Key_one", "WebBot100U22Key_two"])
        XCTAssertEqual(error(Storage.checkRestoreAvailability(account: next, botId: shop, key: "one")), .storageNotEmpty)
    }

    func testValuesOfAnotherSignedInAccountAreNotOffered() {
        XCTAssertNil(set("a", "one", account("11")))
        let next = account("22", active: ["11", "22"])
        XCTAssertNil(error(Storage.getValue(account: next, botId: shop, key: "one")))
        XCTAssertEqual(restorable("one", next), [])
        XCTAssertEqual(error(Storage.transferAllValues(account: next, fromUuid: "11", botId: shop)), .unknown)
        XCTAssertEqual(error(Storage.transferAllValues(account: next, fromUuid: "1U1", botId: shop)), .unknown)
        XCTAssertEqual(value("one", account("11")), "a")
    }

    func testAFailingStoreIsAnError() {
        XCTAssertNil(set("a", "one", account("11")))
        secrets.fails = true
        XCTAssertEqual(set("b", "one", account("11")), .unknown)
        XCTAssertEqual(set(nil, "one", account("11")), .unknown)
        XCTAssertEqual(error(Storage.getValue(account: account("11"), botId: shop, key: "one")), .unknown)
        XCTAssertEqual(error(Storage.clearStorage(account: account("11"), botId: shop)), .unknown)
        secrets.fails = false
        XCTAssertEqual(value("one", account("11")), "a")
    }
}
