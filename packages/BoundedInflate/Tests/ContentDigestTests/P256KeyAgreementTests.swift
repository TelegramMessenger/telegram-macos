@testable import ContentDigest
import XCTest

final class P256KeyAgreementTests: XCTestCase {
    private let order = "ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551"
    private let prime = "ffffffff00000001000000000000000000000000ffffffffffffffffffffffff"

    private func bytes(_ text: String) -> [UInt8] {
        let digits = text.compactMap(\.hexDigitValue)
        return stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] * 16 + digits[$0 + 1]) }
    }

    private func check(_ scalar: String, _ x: String, _ y: String, _ peerX: String, _ peerY: String, _ secret: String, line: UInt = #line) throws {
        let key = try XCTUnwrap(P256KeyAgreement(scalar: bytes(scalar)), line: line)
        XCTAssertEqual(key.x, bytes(x), line: line)
        XCTAssertEqual(key.y, bytes(y), line: line)
        XCTAssertEqual(key.sharedSecret(x: bytes(peerX), y: bytes(peerY))?.bytes, bytes(secret), line: line)
    }

    func testAgreesLikeThePublishedExamples() throws {
        try check("7d7dc5f71eb29ddaf80d6214632eeae03d9058af1fb6d22ed80badb62bc1a534", "ead218590119e8876b29146ff89ca61770c4edbbf97d38ce385ed281d8a6b230", "28af61281fd35e2fa7002523acc85a429cb06ee6648325389f59edfce1405141",
                  "700c48f77f56584c5cc632ca65640db91b6bacce3a4df6b42ce7cc838833d287", "db71e509e3fd9b060ddb20ba5c51dcc5948d46fbf640dfe0441782cab85fa4ac", "46fc62106420ff012e54a434fbdd2d25ccc5852060561e68040dd7778997bd7b")
        let first = ("c88f01f510d9ac3f70a292daa2316de544e9aab8afe84049c62a9c57862d1433", "dad0b65394221cf9b051e1feca5787d098dfe637fc90b9ef945d0c3772581180", "5271a0461cdb8252d61f1c456fa3e59ab1f45b33accf5f58389e0577b8990bb3")
        let second = ("c6ef9c5d78ae012a011164acb397ce2088685d8f06bf9be0b283ab46476bee53", "d12dfb5289c8d4f81208b70270398c342296970a0bccb74c736fc7554494bf63", "56fbf3ca366cc23e8157854c13c58d6aac23f046ada30f8353e74f33039872ab")
        try check(first.0, first.1, first.2, second.1, second.2, "d6840f6b42f6edafd13116e0e12565202fef8e9ece7dce03812464d04b9442de")
        try check(second.0, second.1, second.2, first.1, first.2, "d6840f6b42f6edafd13116e0e12565202fef8e9ece7dce03812464d04b9442de")
    }

    func testHandlesTheEdgesOfTheScalarRange() throws {
        let one = String(repeating: "0", count: 63) + "1", two = String(repeating: "0", count: 63) + "2"
        let base = ("6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296", "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5")
        let double = ("7cf27b188d034f7e8a52380304b51ac3c08969e277f21b35a60b48fc47669978", "07775510db8ed040293d9ac69f7430dbba7dade63ce982299e04b79d227873d1")
        try check(one, base.0, base.1, double.0, double.1, double.0)
        try check(two, double.0, double.1, base.0, base.1, double.0)
        try check(String(order.dropLast()) + "0", base.0, "b01cbd1c01e58065711814b583f061e9d431cca994cea1313449bf97c840ae0a", double.0, double.1, double.0)
        try check(String(order.dropLast(2)) + "4f", double.0, "f888aaee24712fc0d6c26539608bcf244582521ac3167dd661fb4862dd878c2e", base.0, base.1, double.0)
        for scalar in [String(repeating: "0", count: 64), order, String(order.dropLast()) + "2", String(repeating: "f", count: 64), "01", one + "00"] {
            XCTAssertNil(P256KeyAgreement(scalar: bytes(scalar)), scalar)
        }
    }

    func testAgreesForEveryDigitOfTheScalar() throws {
        let rising = String(repeating: "0123456789abcdef", count: 4), falling = String(repeating: "fedcba9876543210", count: 4)
        let first = ("d8cd12ea5c67f2f8a00c1124893edcfa6754c4d6cede6be13bdf2295c810a97f", "a5a89d2d2a360c0ca9a4d6c7c9ed4b28d3e199d6627f2e696d689c310a5b0f48")
        let second = ("557b119063cf7ca9f131b4c4e36917e9b2c53f9799a2007e7bfec044be1ed541", "04197a1dc8a7f1430b8778c2904d448c7654b9dbb19d7190e49fe271537ca49e")
        try check(rising, first.0, first.1, second.0, second.1, "ea02474f30463aec881615af76abb4d32f982066fc37576a15e7bfc395921ff2")
        try check(falling, second.0, second.1, first.0, first.1, "ea02474f30463aec881615af76abb4d32f982066fc37576a15e7bfc395921ff2")
        let sparse = try XCTUnwrap(P256KeyAgreement(scalar: bytes("f" + String(repeating: "0", count: 63))))
        XCTAssertEqual(sparse.x, bytes("03312db942a865b89af41a5ce58fa00339902e0c0a9f9b846414d65d3c119eff"))
        XCTAssertEqual(sparse.y, bytes("6e3eda646b3724df104eea317809e86f0aec59db5f515585fe95a3a9f8b1b950"))
    }

    func testFieldKeepsItsLawsNearThePrime() throws {
        let words = ["0000000000000000", "0000000000000001", "00000000ffffffff", "0000000100000000", "ffffffff00000000", "ffffffffffffffff"]
        var values: [P256Field] = []
        for high in words { for middle in words { for low in words {
            if let value = P256Field(bytes: bytes(high + middle + middle + low)) { values.append(value) }
        } } }
        let last = try XCTUnwrap(P256Field(bytes: bytes(String(prime.dropLast()) + "e")))
        XCTAssertNil(P256Field(bytes: bytes(prime)))
        XCTAssertEqual(last + .one, .zero)
        XCTAssertEqual(P256Field.zero - .one, last)
        for (value, other) in zip(values, values.reversed()) {
            XCTAssertEqual(value.squared, value * value)
            XCTAssertEqual((value + other).squared, value.squared + other.squared + value * other + other * value)
            XCTAssertEqual((value + other) * (value - other), value.squared - other.squared)
            XCTAssertEqual(value * last, .zero - value)
            XCTAssertEqual(value * value.inverse, value == .zero ? .zero : .one)
            XCTAssertEqual(P256Field(bytes: value.bytes), value)
        }
    }

    func testRefusesPointsOutsideTheCurve() throws {
        let key = P256KeyAgreement.ephemeral(), peer = P256KeyAgreement.ephemeral(), zero = [UInt8](repeating: 0, count: 32)
        XCTAssertEqual(key.sharedSecret(x: peer.x, y: peer.y)?.bytes, peer.sharedSecret(x: key.x, y: key.y)?.bytes)
        let root = bytes("66485c780e2f83d72433bd5d84a06bb6541c2af31dae871728bf856a174f93f4")
        XCTAssertNotNil(key.sharedSecret(x: zero, y: root))
        XCTAssertNil(key.sharedSecret(x: bytes(prime), y: root))
        XCTAssertNil(key.sharedSecret(x: zero, y: zero))
        XCTAssertNil(key.sharedSecret(x: peer.y, y: peer.x))
        XCTAssertNil(key.sharedSecret(x: Array(peer.x.dropLast()), y: peer.y))
        XCTAssertNil(key.sharedSecret(x: peer.x + [0], y: peer.y))
        XCTAssertNil(key.sharedSecret(x: [], y: []))
        for bit in 0 ..< 256 {
            var y = peer.y
            y[bit / 8] ^= 1 << UInt8(bit % 8)
            XCTAssertNil(key.sharedSecret(x: peer.x, y: y))
        }
    }

    func testMakesANewKeyEachTime() {
        XCTAssertEqual(Set((0 ..< 20).map { _ in P256KeyAgreement.ephemeral().x }).count, 20)
    }

    func testBaseTableAndWindowEdgesMatchGeneralMultiplication() throws {
        var orderBytes = bytes(order)
        var scalars: [[UInt8]] = [
            [UInt8](repeating: 0, count: 31) + [1],
            [UInt8](repeating: 0, count: 31) + [2],
            [UInt8](repeating: 0, count: 31) + [15],
            [UInt8](repeating: 0, count: 31) + [16],
            [UInt8](repeating: 0, count: 31) + [17],
            [UInt8](repeating: 0, count: 31) + [31],
            [UInt8](repeating: 0, count: 31) + [32],
            [0x80] + [UInt8](repeating: 0, count: 31),
            [0xc0] + [UInt8](repeating: 0, count: 31),
            [0x7f] + [UInt8](repeating: 0xff, count: 31),
        ]
        for delta in 1 ... 34 {
            var s = orderBytes
            var borrow = delta
            for index in stride(from: 31, through: 0, by: -1) {
                let value = Int(s[index]) - borrow
                if value < 0 {
                    s[index] = UInt8(value + 256)
                    borrow = 1
                } else {
                    s[index] = UInt8(value)
                    borrow = 0
                    break
                }
            }
            scalars.append(s)
        }
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15
        for _ in 0 ..< 40 {
            var s = [UInt8](repeating: 0, count: 32)
            for i in 0 ..< 32 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                s[i] = UInt8(truncatingIfNeeded: state >> 56)
            }
            s[0] &= 0x7f
            scalars.append(s)
        }
        for scalar in scalars {
            let fromBase = try XCTUnwrap(P256Point.multipliedBase(bySecret: scalar).coordinates)
            let fromGeneral = try XCTUnwrap(P256Point.base.multiplied(bySecret: scalar).coordinates)
            XCTAssertEqual(fromBase.x, fromGeneral.x)
            XCTAssertEqual(fromBase.y, fromGeneral.y)
        }
        let zeroScalar = [UInt8](repeating: 0, count: 32)
        XCTAssertNil(P256Point.multipliedBase(bySecret: zeroScalar).coordinates)
        XCTAssertNil(P256Point.base.multiplied(bySecret: zeroScalar).coordinates)
        XCTAssertNil(P256Point.multipliedBase(bySecret: orderBytes).coordinates)
        XCTAssertNil(P256Point.base.multiplied(bySecret: orderBytes).coordinates)
        let nextToOrder = Array(orderBytes.dropLast()) + [orderBytes[31] + 1]
        XCTAssertEqual(P256Point.multipliedBase(bySecret: nextToOrder).coordinates?.y, P256Point.base.coordinates?.y)
        XCTAssertEqual(P256Point.base.multiplied(bySecret: nextToOrder).coordinates?.y, P256Point.base.coordinates?.y)
        let sample = try XCTUnwrap(P256Field(bytes: bytes("7d7dc5f71eb29ddaf80d6214632eeae03d9058af1fb6d22ed80badb62bc1a534")))
        XCTAssertEqual(sample.doubled, sample + sample)
        XCTAssertEqual(sample.negated, .zero - sample)
        XCTAssertEqual(P256Field.zero.negated, .zero)
        orderBytes.overwrite(with: 0)
    }
}
