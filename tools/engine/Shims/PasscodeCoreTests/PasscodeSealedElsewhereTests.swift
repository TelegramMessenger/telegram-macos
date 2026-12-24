import LocalAuthentication
import XCTest
@testable import PasscodeCore

private struct Sealed {
    let system: String
    let credential: String
    let device: String
    let derivedKey: String
}

private final class SealedStorage: PasscodeStorage {
    var items: [String: Data]

    init(_ sealed: Sealed) {
        self.items = ["credential": Data(base64Encoded: sealed.credential)!, "device": Data(base64Encoded: sealed.device)!]
    }

    func read(_ account: String, context: LAContext?) throws -> Data? {
        return self.items[account]
    }

    func write(_ data: Data, account: String, biometric: Bool) throws {
        self.items[account] = data
    }

    func remove(_ account: String) throws {
        self.items[account] = nil
    }
}

final class PasscodeSealedElsewhereTests: XCTestCase {
    private static let code = "made up ключ"

    private static let sealed = [
        Sealed(system: "the Mac app's sources on macOS",
            credential: "eyJpZCI6IkZEMTA5M0E3LTkzNTctNEYzRS05OTE5LTZBMjcyQzFEQjk3QiIsInZlcnNpb24iOjEsImJpb21ldHJpY0NsZWFudXAiOltdLCJraW5kIjoiYWxwaGFudW1lcmljIiwid3JhcHBlZEtleSI6IlJNWlQ4YW80RVhjRFlWTmo5UG5jWnFndWVabGtwTmY0YnhLUXcyRU1leHJsS082d0NnTlwvZHBWMVNUNnpnSDArY1hZWFIraGw4VEVoZ2psOCIsIml0ZXJhdGlvbnMiOjIzNTE4NzAsInJldmlzaW9uIjoyLCJtYW5hZ2VkUGFzc2NvZGUiOnRydWUsIndhbGxldFByb3RlY3Rpb24iOnRydWUsInNhbHQiOiJtcldmQlp6bGFGdXhLMEx2ZkFYWEhnPT0ifQ==",
            device: "FV3CQGY1Tr0Z8aHMuBrO/TY5ZyfwTOWCxNqV5+/Yvk8=",
            derivedKey: "jtNCCnjHLHNTQv9Wv5b/Kc1gM4NDfH9UwyIASfqPUFU="),
        Sealed(system: "this package on Linux",
            credential: "eyJpZCI6IkQ2QURGRjI5LTZFRDAtNDQxNS05QzI4LUJFQTI0NjRDQzBBQiIsIndyYXBwZWRLZXkiOiJEekpxZ245UDRlVjRFZWFkWm11Y0k1bHBUbDkyQ3JGMUV1eHVzMTc0TmhpXC9ObHRqdnVMU243S2JaSGhJTjVqdDd0ajN0UEt1OWRiVmdnZHEiLCJ3YWxsZXRQcm90ZWN0aW9uIjp0cnVlLCJyZXZpc2lvbiI6MiwiaXRlcmF0aW9ucyI6MjQyNjQyNSwiYmlvbWV0cmljQ2xlYW51cCI6W10sInNhbHQiOiJiYzBFMkNSUld0RFU0d0p6dWVIQnZBPT0iLCJtYW5hZ2VkUGFzc2NvZGUiOnRydWUsImtpbmQiOiJhbHBoYW51bWVyaWMiLCJ2ZXJzaW9uIjoxfQ==",
            device: "nxvKkxlc+No7oZ5Yak5nwmx9iTFj9TFck07BwiI2lmM=",
            derivedKey: "KBYO0jlSKhge5us7yjLQ0OjlzRp9Cs329A6mibFikLY="),
    ]

    override func setUp() {
        super.setUp()
        PasscodeSession.setApplicationAvailable(true)
    }

    override func tearDown() {
        PasscodeSession.setApplicationAvailable(false)
        super.tearDown()
    }

    private func derivedKey(_ storage: SealedStorage, code: String) throws -> Data {
        return try PasscodeCredentialStore(storage: storage).verify(code, scope: .resource(namespace: "wallet")).withDerivedKey(namespace: "wallet", domain: "telegram.wallet.dek.v1") { $0 }
    }

    private func assertRefused(_ storage: SealedStorage, code: String, _ message: String, line: UInt = #line) {
        XCTAssertThrowsError(try self.derivedKey(storage, code: code), message, line: line) { error in
            XCTAssertEqual(error as? PasscodeError, .invalidCode, message, line: line)
        }
    }

    func testAPasscodeSetOnEitherSystemOpensHere() throws {
        for sealed in Self.sealed {
            let storage = SealedStorage(sealed)
            XCTAssertEqual(try self.derivedKey(storage, code: Self.code), Data(base64Encoded: sealed.derivedKey), sealed.system)
            let store = PasscodeCredentialStore(storage: storage)
            _ = try store.setPasscode("123456", kind: .digits6, session: store.verify(Self.code, scope: .managePasscode))
            XCTAssertEqual(try self.derivedKey(storage, code: "123456"), Data(base64Encoded: sealed.derivedKey), sealed.system)
            self.assertRefused(storage, code: Self.code, sealed.system)
        }
    }

    func testAnotherCodeOrAnotherComputerOpensNothing() throws {
        for sealed in Self.sealed {
            self.assertRefused(SealedStorage(sealed), code: "made up", sealed.system)
            let storage = SealedStorage(sealed)
            storage.items["device"] = try PasscodeCrypto.random(32)
            self.assertRefused(storage, code: Self.code, sealed.system)
        }
    }
}
