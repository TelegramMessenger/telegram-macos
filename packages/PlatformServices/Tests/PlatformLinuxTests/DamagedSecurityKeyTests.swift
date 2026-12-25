#if os(Linux)
@testable import ContentDigest
import Foundation
@testable import PlatformLinux
import PlatformServices
@testable import SecurityKeyFixtures
import XCTest

final class DamagedSecurityKeyTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var mixed = (state ^ state >> 30) &* 0xbf58_476d_1ce4_e5b9
            mixed = (mixed ^ mixed >> 27) &* 0x94d0_49bb_1331_11eb
            return mixed ^ mixed >> 31
        }
    }

    private static let seed: UInt64 = 1
    private static let ceremonies = 60
    private static let messages = 50_000
    private var generator = Generator(state: seed)

    private func number(_ range: Range<Int>) -> Int { Int.random(in: range, using: &generator) }
    private func happens(oneIn count: Int) -> Bool { number(0 ..< count) == 0 }
    private func random(_ count: Int) -> [UInt8] { (0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) } }

    private func damaged(_ bytes: [UInt8]) -> [UInt8] {
        var bytes = bytes
        for _ in 0 ... number(0 ..< 3) {
            let position = number(0 ..< bytes.count + 1), rest = bytes.count - position
            switch number(0 ..< 5) {
            case 0 where rest > 0: bytes[position] ^= 1 << UInt8(number(0 ..< 8))
            case 1 where rest > 0: bytes[position] = [0, 0x17, 0x18, 0x1b, 0x3b, 0x58, 0x5b, 0x78, 0x7f, 0x81, 0x9b, 0xa1, 0xbb, 0xf5, 0xff][number(0 ..< 15)]
            case 2: bytes.removeLast(rest)
            case 3: bytes.insert(contentsOf: bytes.suffix(number(0 ..< 40)), at: position)
            default: bytes.removeSubrange(position ..< position + min(rest, number(1 ..< 5)))
            }
        }
        return bytes
    }

    private func damaged(_ value: CBORValue) -> CBORValue {
        switch value {
        case .map(var entries) where !entries.isEmpty && !happens(oneIn: 8):
            let key = entries.keys.sorted { $0.encoded.lexicographicallyPrecedes($1.encoded) }[number(0 ..< entries.count)]
            entries[key] = happens(oneIn: 4) ? nil : entries[key].map { damaged($0) }
            return .map(entries)
        case .list(var values) where !values.isEmpty && !happens(oneIn: 8):
            let index = number(0 ..< values.count)
            values[index] = damaged(values[index])
            return .list(values)
        case let .bytes(bytes) where !happens(oneIn: 4): return .bytes(damaged(bytes))
        default:
            let numbers: [CBORValue] = [0, 1, 2, 63, 64, 255, 256, .unsigned(.max), .unsigned(1 << 63), -1, .negative(.max), .negative(1 << 63)]
            let others: [CBORValue] = ["", "FIDO_2_0", "\u{202e}\n", .bytes([]), .bytes(random(number(0 ..< 300))), .list([]), .list(["U2F_V2"]), [:], ["id": 1], true, false, .null]
            return (numbers + others)[number(0 ..< numbers.count + others.count)]
        }
    }

    private func key() -> SimulatedSecurityKey {
        let key = SimulatedSecurityKey()
        key.keepalives = number(0 ..< 3)
        key.pin = happens(oneIn: 3) ? nil : "1234"
        key.fingers = happens(oneIn: 3) ? [happens(oneIn: 2), happens(oneIn: 2), true] : nil
        key.pinProtocols = happens(oneIn: 2) ? [1] : [2, 1]
        key.options["pinUvAuthToken"] = happens(oneIn: 3) ? nil : true
        if happens(oneIn: 3) { key.versions = ["FIDO_2_0"] }
        key.passkeys = (0 ... number(0 ..< 3)).map { _ in
            SimulatedSecurityKey.Passkey(relyingParty: "telegram.org", user: ["id": .bytes(random(8)), "name": "Ann"], id: random(48), scalar: [0x7f] + random(31), needsVerification: false)
        }
        let rarity = number(2 ..< 30)
        key.alterAnswer = { [unowned self] _, answer in
            guard happens(oneIn: rarity), !answer.isEmpty else { return answer }
            guard let value = CBORValue(encoded: Array(answer.dropFirst())), !happens(oneIn: 3) else { return damaged(answer) }
            return [0] + damaged(value).encoded
        }
        key.alterReport = { [unowned self] report in
            guard happens(oneIn: rarity * 4) else { return [report] }
            switch number(0 ..< 6) {
            case 0: return []
            case 1: return [report, report]
            case 2: return [damaged(report)]
            case 3: return [Array((damaged(report) + random(64)).prefix(64))]
            case 4: return [report.prefix(4) + random(60), report]
            default: return [random(64), report]
            }
        }
        return key
    }

    private func finishes(_ isRegistration: Bool) throws -> Bool {
        let keys = (0 ... number(0 ..< 8) / 7).map { _ in key() }, dialog = ScriptedDialog(), limits = SecurityKeyCeremony.Limits(step: 1, total: 2, silence: 0.002, rescan: 0.001)
        dialog.steps = [.type(happens(oneIn: 8) ? "4321" : "1234"), happens(oneIn: 4) ? .decline : .accept, .accept]
        let devices = SecurityKeyDevices(names: { [unowned self] in
            keys.forEach { $0.isAttached = !happens(oneIn: 50) }
            return keys.indices.filter { keys[$0].isAttached }.map(String.init)
        }, connect: { name in keys[Int(name) ?? 0] })
        let ceremony = SecurityKeyCeremony(devices: devices, dialog: dialog, limits: limits, parentWindow: nil, text: { $0.english }, show: { _ in })
        let clientData = try XCTUnwrap(PlatformPasskeyClientData(isRegistration ? .registration : .signIn, relyingParty: "telegram.org", challenge: Data([1, 2, 3])))
        do {
            if isRegistration {
                let registration = try ceremony.register(PlatformPasskeyRegistrationRequest(relyingParty: "telegram.org", challenge: Data([1, 2, 3]), userName: "Ann", userID: Data([1])), clientData)
                let attestation = try XCTUnwrap(CBORValue(encoded: [UInt8](registration.attestation)))
                XCTAssertEqual(SecurityKeyAuthenticatorData(attestation["authData"], relyingParty: "telegram.org")?.newCredentialID, [UInt8](registration.credentialID))
            } else {
                let assertion = try ceremony.signIn(clientData)
                XCTAssertFalse(assertion.credentialID.isEmpty)
                XCTAssertTrue((1 ... 64).contains(assertion.userID.count))
                XCTAssertNotNil(SecurityKeyAuthenticatorData(.bytes([UInt8](assertion.authenticatorData)), relyingParty: "telegram.org"))
                XCTAssertNotNil(SecurityKeySignature(.bytes([UInt8](assertion.signature))))
            }
            return true
        } catch is SecurityKeyFailure {
            return false
        }
    }

    func testEndsEveryCeremonyWithADamagedKey() throws {
        var finished = 0, slowest: TimeInterval = 0
        for round in 0 ..< Self.ceremonies {
            let start = PlatformClock.now
            finished += try finishes(round % 3 == 0) ? 1 : 0
            slowest = max(slowest, PlatformClock.now - start)
        }
        XCTAssertGreaterThan(finished, Self.ceremonies / 10)
        XCTAssertLessThan(finished, Self.ceremonies * 9 / 10)
        XCTAssertLessThan(slowest, 4)
    }

    func testReadsOnlyCanonicalCBOR() {
        let point = CBORValue.bytes(random(32)), answer: CBORValue = [1: ["id": .bytes(random(48)), "type": "public-key"], 2: .bytes(random(37)), 3: [1: 2, 3: -7, -1: 1, -2: point, -3: point], 4: .list([1, 300, 70_000, .unsigned(.max), true, .null])]
        let encoded = answer.encoded
        var accepted = 0
        for _ in 0 ..< Self.messages {
            let bytes = damaged(encoded)
            guard let value = CBORValue(encoded: bytes) else { continue }
            accepted += 1
            let again = value.encoded
            if again != bytes { XCTAssertTrue(String(decoding: bytes, as: UTF8.self).contains("\u{fffd}") && CBORValue(encoded: again) != nil) }
        }
        XCTAssertGreaterThan(accepted, Self.messages / 100)
    }
}
#endif
