import ContentDigest
import Foundation

final class PDFCipher {
    private enum Method { case none, stream, blocks, longBlocks }

    private static let padding: [UInt8] = [0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41, 0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08, 0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80, 0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A]

    let keepsMetadata: Bool
    private let key: [UInt8]
    private let strings: Method, streams: Method

    init?(_ values: [String: PDFObject], id: [UInt8], file: PDFFile) {
        guard values["Filter"]?.name ?? "Standard" == "Standard", let version = values["V"]?.integer, let revision = values["R"]?.integer,
              let owner = values["O"]?.string, let user = values["U"]?.string else { return nil }
        let isOpenMetadata = values["EncryptMetadata"]?.flag == false
        keepsMetadata = isOpenMetadata
        var length = (values["Length"]?.integer ?? 40) / 8, methods = (Method.stream, Method.stream)
        if version >= 4 {
            let filters = file.dictionary(values["CF"]) ?? [:]
            func method(_ key: String) -> Method {
                guard let name = values[key]?.name, name != "Identity", let filter = file.dictionary(filters[name]) else { return .none }
                switch file.name(filter["CFM"]) {
                case "V2": return .stream
                case "AESV2": return .blocks
                case "AESV3": return .longBlocks
                default: return .none
                }
            }
            methods = (method("StrF"), method("StmF"))
            length = 16
        }
        if version == 1 { length = 5 }
        (strings, streams) = methods
        guard (5 ... 16).contains(length) || version == 5 else { return nil }
        if version == 5 {
            guard user.count >= 48, let wrapped = values["UE"]?.string, wrapped.count >= 32,
                  let check = Self.hash(Array(user[32 ..< 40]), revision), check == Array(user[0 ..< 32]), let secret = Self.hash(Array(user[40 ..< 48]), revision) else { return nil }
            key = PDFBlockCipher(secret).decrypt(wrapped[0 ..< 32], vector: [UInt8](repeating: 0, count: 16))
            return
        }
        guard owner.count >= 32, user.count >= 16, let rights = values["P"]?.number, abs(rights) < 1e10 else { return nil }
        let bits = UInt32(truncatingIfNeeded: Int(rights))
        var seed: [UInt8] = Self.padding
        seed.append(contentsOf: owner[0 ..< 32])
        for shift: UInt32 in [0, 8, 16, 24] { seed.append(UInt8(truncatingIfNeeded: bits >> shift)) }
        seed.append(contentsOf: id)
        if revision >= 4, isOpenMetadata { seed += [255, 255, 255, 255] }
        var digest = PDFDigest.md5(seed)
        if revision >= 3 { for _ in 0 ..< 50 { digest = PDFDigest.md5(Array(digest[0 ..< length])) } }
        key = Array(digest[0 ..< length])
        if revision == 2 {
            guard PDFDigest.rc4(key, Self.padding[...]).elementsEqual(user.prefix(32)) else { return nil }
        } else {
            var check = PDFDigest.md5(Self.padding + id)
            for step in 0 ..< UInt8(20) { check = PDFDigest.rc4(key.map { $0 ^ step }, check[...]) }
            guard check.elementsEqual(user.prefix(16)) else { return nil }
        }
    }

    private static func hash(_ salt: [UInt8], _ revision: Int) -> [UInt8]? {
        var value = SHA256Digest.hash(salt)
        guard revision >= 6 else { return value }
        for round in 0 ..< 1024 {
            let block = [[UInt8]](repeating: value, count: 64).flatMap { $0 }
            let mixed = PDFBlockCipher(Array(value[0 ..< 16])).encrypt(block, vector: Array(value[16 ..< 32]))
            switch mixed[0 ..< 16].reduce(0, { $0 + Int($1) }) % 3 {
            case 0: value = SHA256Digest.hash(mixed)
            case 1: value = SHA512Digest.hash384(mixed)
            default: value = SHA512Digest.hash(mixed)
            }
            if round >= 63, Int(mixed[mixed.count - 1]) <= round - 31 { return Array(value[0 ..< 32]) }
        }
        return nil
    }

    func decrypt(_ bytes: ArraySlice<UInt8>, _ reference: PDFReference, isString: Bool) -> [UInt8] {
        let method = isString ? strings : streams
        if method == .none { return Array(bytes) }
        var key = key
        if method != .longBlocks {
            key += [UInt8(truncatingIfNeeded: reference.number), UInt8(truncatingIfNeeded: reference.number >> 8), UInt8(truncatingIfNeeded: reference.number >> 16),
                    UInt8(truncatingIfNeeded: reference.generation), UInt8(truncatingIfNeeded: reference.generation >> 8)]
            if method == .blocks { key += [0x73, 0x41, 0x6C, 0x54] }
            key = Array(PDFDigest.md5(key)[0 ..< min(16, self.key.count + 5)])
        }
        if method == .stream { return PDFDigest.rc4(key, bytes) }
        guard bytes.count >= 32 else { return [] }
        let vector = Array(bytes.prefix(16)), body = bytes.dropFirst(16)
        var plain = PDFBlockCipher(key).decrypt(body.prefix(body.count / 16 * 16), vector: vector)
        if let last = plain.last, last >= 1, last <= 16 { plain.removeLast(Int(last)) }
        return plain
    }
}

enum PDFDigest {
    private static let sines = (1 ... 64).map { UInt32(abs(sin(Double($0))) * 4_294_967_296) }
    private static let turns: [UInt32] = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21]

    static func md5(_ message: [UInt8]) -> [UInt8] {
        var padded = message + [0x80], state: [UInt32] = [0x6745_2301, 0xEFCD_AB89, 0x98BA_DCFE, 0x1032_5476]
        while padded.count % 64 != 56 { padded.append(0) }
        padded += (0 ..< 8).map { UInt8(truncatingIfNeeded: (message.count * 8) >> ($0 * 8)) }
        for start in stride(from: 0, to: padded.count, by: 64) {
            var words = [UInt32](repeating: 0, count: 16)
            for index in 0 ..< 64 { words[index / 4] |= UInt32(padded[start + index]) << UInt32(index % 4 * 8) }
            var (a, b, c, d) = (state[0], state[1], state[2], state[3])
            for step in 0 ..< 64 {
                let mix: UInt32, word: Int
                switch step / 16 {
                case 0: (mix, word) = (b & c | ~b & d, step)
                case 1: (mix, word) = (d & b | ~d & c, (5 * step + 1) % 16)
                case 2: (mix, word) = (b ^ c ^ d, (3 * step + 5) % 16)
                default: (mix, word) = (c ^ (b | ~d), 7 * step % 16)
                }
                let sum = a &+ mix &+ sines[step] &+ words[word], turn = turns[step / 16 * 4 + step % 4]
                (a, d, c, b) = (d, c, b, b &+ (sum << turn | sum >> (32 - turn)))
            }
            state = [state[0] &+ a, state[1] &+ b, state[2] &+ c, state[3] &+ d]
        }
        return state.flatMap { word in (0 ..< 4).map { UInt8(truncatingIfNeeded: word >> UInt32($0 * 8)) } }
    }

    static func rc4(_ key: [UInt8], _ bytes: ArraySlice<UInt8>) -> [UInt8] {
        guard !key.isEmpty else { return Array(bytes) }
        var state = (0 ... 255).map { UInt8($0) }, second = 0
        for first in 0 ..< 256 {
            second = (second + Int(state[first]) + Int(key[first % key.count])) & 255
            state.swapAt(first, second)
        }
        var first = 0
        second = 0
        return bytes.map { byte in
            first = (first + 1) & 255
            second = (second + Int(state[first])) & 255
            state.swapAt(first, second)
            return byte ^ state[(Int(state[first]) + Int(state[second])) & 255]
        }
    }
}

struct PDFBlockCipher {
    private static let tables: (forward: [UInt8], backward: [UInt8]) = {
        var forward = [UInt8](repeating: 0, count: 256), backward = forward, p: UInt8 = 1, q: UInt8 = 1
        repeat {
            p = p ^ double(p)
            q ^= q << 1
            q ^= q << 2
            q ^= q << 4
            if q & 0x80 != 0 { q ^= 0x09 }
            func turn(_ count: UInt8) -> UInt8 { q << count | q >> (8 - count) }
            forward[Int(p)] = q ^ turn(1) ^ turn(2) ^ turn(3) ^ turn(4) ^ 0x63
        } while p != 1
        forward[0] = 0x63
        for index in 0 ..< 256 { backward[Int(forward[index])] = UInt8(index) }
        return (forward, backward)
    }()

    private static let products: [[UInt8]] = [9, 11, 13, 14].map { factor in
        (0 ..< 256).map { value in
            var sum: UInt8 = 0, power = UInt8(value)
            for bit in 0 ..< 4 {
                if factor >> bit & 1 != 0 { sum ^= power }
                power = double(power)
            }
            return sum
        }
    }

    private static func double(_ value: UInt8) -> UInt8 { value << 1 ^ (value & 0x80 != 0 ? 0x1B : 0) }

    private let keys: [UInt8]
    private let rounds: Int

    init(_ key: [UInt8]) {
        let size = key.count
        rounds = size / 4 + 6
        var keys = key, power: UInt8 = 1
        while keys.count < (rounds + 1) * 16 {
            var word = Array(keys[(keys.count - 4)...])
            if keys.count % size == 0 {
                word = [word[1], word[2], word[3], word[0]].map { Self.tables.forward[Int($0)] }
                word[0] ^= power
                power = Self.double(power)
            } else if size > 24, keys.count % size == 16 {
                word = word.map { Self.tables.forward[Int($0)] }
            }
            for byte in word { keys.append(byte ^ keys[keys.count - size]) }
        }
        self.keys = keys
    }

    func encrypt(_ bytes: [UInt8], vector: [UInt8]) -> [UInt8] {
        var output = bytes, last = vector, state = vector
        let table = Self.tables.forward
        for start in stride(from: 0, to: bytes.count - 15, by: 16) {
            for index in 0 ..< 16 { state[index] = bytes[start + index] ^ last[index] ^ keys[index] }
            for round in 1 ... rounds {
                for index in 0 ..< 16 { last[index] = table[Int(state[(index + index % 4 * 4) % 16])] }
                if round < rounds {
                    for column in stride(from: 0, to: 16, by: 4) {
                        let all = last[column] ^ last[column + 1] ^ last[column + 2] ^ last[column + 3], first = last[column]
                        for row in 0 ..< 4 { state[column + row] = last[column + row] ^ all ^ Self.double(last[column + row] ^ (row == 3 ? first : last[column + row + 1])) }
                    }
                } else {
                    state = last
                }
                for index in 0 ..< 16 { state[index] ^= keys[round * 16 + index] }
            }
            last = state
            for index in 0 ..< 16 { output[start + index] = state[index] }
        }
        return output
    }

    func decrypt(_ bytes: ArraySlice<UInt8>, vector: [UInt8]) -> [UInt8] {
        let input = Array(bytes), table = Self.tables.backward, nine = Self.products[0], eleven = Self.products[1], thirteen = Self.products[2], fourteen = Self.products[3]
        var output = input, state = [UInt8](repeating: 0, count: 16), mixed = state
        for start in stride(from: 0, to: input.count - 15, by: 16) {
            for index in 0 ..< 16 { state[index] = input[start + index] ^ keys[rounds * 16 + index] }
            for round in stride(from: rounds - 1, through: 0, by: -1) {
                for index in 0 ..< 16 { mixed[(index + index % 4 * 4) % 16] = table[Int(state[index])] }
                for index in 0 ..< 16 { mixed[index] ^= keys[round * 16 + index] }
                if round > 0 {
                    for column in stride(from: 0, to: 16, by: 4) {
                        let (a, b, c, d) = (Int(mixed[column]), Int(mixed[column + 1]), Int(mixed[column + 2]), Int(mixed[column + 3]))
                        state[column] = fourteen[a] ^ eleven[b] ^ thirteen[c] ^ nine[d]
                        state[column + 1] = nine[a] ^ fourteen[b] ^ eleven[c] ^ thirteen[d]
                        state[column + 2] = thirteen[a] ^ nine[b] ^ fourteen[c] ^ eleven[d]
                        state[column + 3] = eleven[a] ^ thirteen[b] ^ nine[c] ^ fourteen[d]
                    }
                } else {
                    state = mixed
                }
            }
            for index in 0 ..< 16 { output[start + index] = state[index] ^ (start == 0 ? vector[index] : input[start - 16 + index]) }
        }
        return output
    }
}
