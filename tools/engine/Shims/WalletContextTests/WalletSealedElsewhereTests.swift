import XCTest
@testable import PasscodeCore
@testable import WalletContext

private struct Sealed {
    let system: String
    let credential: String
    let device: String
    let envelope: String
}

private final class SealedStorage: PasscodeStorage {
    private var items: [String: Data]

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

final class WalletSealedElsewhereTests: XCTestCase {
    private static let sealed = [
        Sealed(system: "the Mac app's sources on macOS",
            credential: "eyJzYWx0IjoidytyNTN3WWdtbldMZm9DczlDME5BUT09IiwiYmlvbWV0cmljQ2xlYW51cCI6W10sInJldmlzaW9uIjoyLCJ3cmFwcGVkS2V5IjoiTXVxM1pINUs2TDhaRkFMN2ppdzZ3QmZTTzc5YkVrY29YRjlFQ2U2enRqUFdQa1NwQ2RBXC8yNkIrUERCYjVvTTJJSmRjZFZtUzNvd1ptTUNOIiwiaWQiOiJEMUQ2MUE0OS1GNjVELTQ0Q0QtOTYzRC0yMDNGQzUwNzlBNjQiLCJpdGVyYXRpb25zIjoxNzUwMDAwLCJtYW5hZ2VkUGFzc2NvZGUiOnRydWUsInZlcnNpb24iOjEsIndhbGxldFByb3RlY3Rpb24iOnRydWUsImtpbmQiOiJhbHBoYW51bWVyaWMifQ==",
            device: "7NT7PXsmyQuwgATVFEAn8yAp/pa5i2QQc+yg1iUMfLE=",
            envelope: "eyJ3cmFwcGVkRGVrIjoiWjgyVWUrOGUzdGR3cGdNSUpQSTB1eHJIZzRkQXNlb2x5M0l4dVByU0x6V3lROTBBbmRucWZBbXlabVJEY1JsZHVOUEYzbTdGMUo2VWxhYnciLCJzZWNyZXRJZCI6IkE4QzlDRDEwLUNGQTEtNEZBMi04MEYxLTVBMTg2RkNGNzc3NSIsImNpcGhlcnRleHQiOiJVQVhJTmNQN2VSR0VQaTNaanpCN1hhS1Q3ajRHS0pCQ3N3cVlZRVZsTDFyUVFJTkdjU2QyWUhjMGFSSFpvemEycVJFK3Q3blwvMmVkYjdjS1kiLCJ2ZXJzaW9uIjoxLCJ2YXVsdElkIjoid2FsbGV0In0="),
        Sealed(system: "this package on Linux",
            credential: "eyJpZCI6IkMxQTZBRUNFLUVGOUMtNDkyMC04NjQ0LTZGM0VEOUMwRUYzNCIsImtpbmQiOiJhbHBoYW51bWVyaWMiLCJtYW5hZ2VkUGFzc2NvZGUiOnRydWUsIml0ZXJhdGlvbnMiOjMwMDAwMDAsInNhbHQiOiJEMW56RmU3UTU0MnIrcHdBenRQSk1nPT0iLCJ2ZXJzaW9uIjoxLCJyZXZpc2lvbiI6Miwid3JhcHBlZEtleSI6ImlJS1wvVEQ3ZnhGYmI1dU5MS1ZzaG9uc3daRGRtcXV5NCtzWkFYZ3Z4MGUxQmpPRkdKZjhrUXIzUER2UFl4OVdUaWNVc1Q3ZHF1em1PcEFoayIsImJpb21ldHJpY0NsZWFudXAiOltdLCJ3YWxsZXRQcm90ZWN0aW9uIjp0cnVlfQ==",
            device: "BNMlYWdGyAVletnIyEyVMLU3uqcxOSAlk7Dxn+jMRW8=",
            envelope: "eyJ2ZXJzaW9uIjoxLCJzZWNyZXRJZCI6IjVGNUI4NERCLUQyQzItNERDNy04QTQ4LUMzMDczN0ZBMDlFNCIsIndyYXBwZWREZWsiOiIxck1FYXNyK3JmaSszaGtSTXpOOU56SG5rQ3ZpYVZmT2RSRE1RdEZOSzJiY2xJVE5QakNjU2RJdzNNVEVUSkVRTVd2Um5jSFdCWFpHXC9OUmUiLCJ2YXVsdElkIjoid2FsbGV0IiwiY2lwaGVydGV4dCI6IkFvMFRITGR6bjRiNVVSQ3dwVkplSWFRUEhnOWpiclcrQmpsTFhwQnBrOHp1eUtDemNcL1lxWGJPNVJuSGNPSFZadTJVRUZtN0VrTG43cGlaSCJ9"),
    ]

    override func setUp() {
        super.setUp()
        PasscodeSession.setApplicationAvailable(true)
    }

    override func tearDown() {
        PasscodeSession.setApplicationAvailable(false)
        super.tearDown()
    }

    func testAWalletSealedOnEitherSystemOpensHereWithItsCode() throws {
        for sealed in Self.sealed {
            let store = PasscodeCredentialStore(storage: SealedStorage(sealed))
            let envelope = try JSONDecoder().decode(WalletSecretEnvelope.self, from: XCTUnwrap(Data(base64Encoded: sealed.envelope)))
            XCTAssertThrowsError(try store.verify("made up", scope: .resource(namespace: "wallet")), sealed.system) { error in
                XCTAssertEqual(error as? PasscodeError, .invalidCode, sealed.system)
            }
            let access = try store.verify("made up ключ", scope: .resource(namespace: "wallet"))
            XCTAssertEqual(try envelope.decrypt(vaultId: "wallet", access: access), Data("made up words that are no phrase".utf8), sealed.system)
            XCTAssertThrowsError(try envelope.decrypt(vaultId: "other", access: access), sealed.system) { error in
                XCTAssertEqual(error as? PasscodeError, .corrupted, sealed.system)
            }
        }
    }
}
