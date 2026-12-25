import ClientNative
import CommonCrypto
import CryptoUtils
import EncryptionProvider
import Foundation

public func MTSha1(_ data: Data) -> Data {
    return CryptoSHA1(data)
}

public func MTSubdataSha1(_ data: Data, _ offset: UInt, _ length: UInt) -> Data {
    let start = data.startIndex + Int(offset)
    return CryptoSHA1(data.subdata(in: start ..< start + Int(length)))
}

public func MTSha256(_ data: Data) -> Data {
    return CryptoSHA256(data)
}

private func aesIge(encrypt: Bool, _ data: Data, _ key: Data, _ iv: inout Data) -> Data? {
    guard key.count == 32, iv.count == 32, data.count % 16 == 0 else {
        return nil
    }
    var bytes = [UInt8](data)
    var vector = [UInt8](iv)
    guard pc_aes_ige(encrypt, [UInt8](key), key.count, &vector, &bytes, bytes.count) else {
        return nil
    }
    iv = Data(vector)
    return Data(bytes)
}

public func MTAesEncrypt(_ data: Data, _ key: Data, _ iv: Data) -> Data? {
    var iv = iv
    return aesIge(encrypt: true, data, key, &iv)
}

public func MTAesDecrypt(_ data: Data, _ key: Data, _ iv: Data) -> Data? {
    var iv = iv
    return aesIge(encrypt: false, data, key, &iv)
}

public func MTAesEncryptInplaceAndModifyIv(_ data: inout Data, _ key: Data, _ iv: inout Data) {
    data = aesIge(encrypt: true, data, key, &iv) ?? Data(count: data.count)
}

public func MTAesDecryptInplaceAndModifyIv(_ data: inout Data, _ key: Data, _ iv: inout Data) {
    data = aesIge(encrypt: false, data, key, &iv) ?? Data(count: data.count)
}

public func MTAesCtrDecrypt(_ data: Data, _ key: Data, _ iv: Data) -> Data? {
    guard key.count == 32, iv.count == 16 else {
        return nil
    }
    var output = [UInt8](repeating: 0, count: data.count)
    return pc_aes_ctr([UInt8](key), key.count, [UInt8](iv), [UInt8](data), &output, data.count) ? Data(output) : nil
}

public func MTPBKDF2(_ data: Data, _ salt: Data, _ rounds: Int32) -> Data? {
    guard rounds > 0 else {
        return nil
    }
    var output = [UInt8](repeating: 0, count: 64)
    return pc_pbkdf2_sha512([UInt8](data), data.count, [UInt8](salt), salt.count, UInt32(rounds), &output, output.count) ? Data(output) : nil
}

private enum BigOperation: Int32 {
    case exponent
    case modularSubtract
    case modularMultiply
    case multiply
    case add
}

private func combine(_ operation: BigOperation, _ a: Data, _ b: Data, _ modulus: Data = Data()) -> Data? {
    var output = [UInt8](repeating: 0, count: a.count + b.count + modulus.count + 1)
    let count = pc_big_combine(operation.rawValue, [UInt8](a), a.count, [UInt8](b), b.count, [UInt8](modulus), modulus.count, &output, output.count)
    return count < 0 ? nil : Data(output.prefix(count))
}

public func MTExp(_ provider: EncryptionProvider, _ base: Data, _ exp: Data, _ modulus: Data) -> Data? {
    return combine(.exponent, base, exp, modulus)
}

public func MTModSub(_ provider: EncryptionProvider, _ a: Data, _ b: Data, _ modulus: Data) -> Data? {
    return combine(.modularSubtract, a, b, modulus)
}

public func MTModMul(_ provider: EncryptionProvider, _ a: Data, _ b: Data, _ modulus: Data) -> Data? {
    return combine(.modularMultiply, a, b, modulus)
}

public func MTMul(_ provider: EncryptionProvider, _ a: Data, _ b: Data) -> Data? {
    return combine(.multiply, a, b)
}

public func MTAdd(_ provider: EncryptionProvider, _ a: Data, _ b: Data) -> Data? {
    return combine(.add, a, b)
}

private func significant(_ data: Data) -> Data {
    return Data(data.drop { $0 == 0 })
}

private func isLess(_ a: Data, _ b: Data) -> Bool {
    let (a, b) = (significant(a), significant(b))
    return a.count == b.count ? a.lexicographicallyPrecedes(b) : a.count < b.count
}

public func MTIsZero(_ provider: EncryptionProvider, _ value: Data) -> Bool {
    return significant(value).isEmpty
}

public func MTCheckIsSafeG(_ g: UInt32) -> Bool {
    return g >= 2 && g <= 7
}

public func MTCheckIsSafeB(_ provider: EncryptionProvider, _ b: Data, _ p: Data) -> Bool {
    return !significant(b).isEmpty && isLess(b, p)
}

public func MTCheckIsSafeGAOrB(_ provider: EncryptionProvider, _ value: Data, _ p: Data) -> Bool {
    let lower = Data([1]) + Data(count: (2048 - 64) / 8)
    guard isLess(lower, p), let upper = combine(.modularSubtract, p, lower, p + Data([0])) else {
        return false
    }
    return isLess(lower, value) && isLess(value, upper)
}

private func hex(_ data: Data) -> String {
    return data.map { String(format: "%02x", $0) }.joined()
}

private let knownPrime = "c71caeb9c6b1c9048e6c522f70f13f73980d40238e3e21c14934d037563d930f48198a0aa7c14058229493d22530f4dbfa336f6e0ac925139543aed44cce7c3720fd51f69458705ac68cd4fe6b6b13abdc9746512969328454f18faf8c595f642477fe96bb2a941d5bcd1d4ac8cc49880708fa9b378e3c4f3a9060bee67cf9a4a4a695811051907e162753b56b0f6b410dba74d8a84b2a14b3144e0ef1284754fd17ed950d5965b4b9dd46582db1178d169c6bc465b0d6ff9ca3928fef5b9ae4e418fc15e83ebea0f87fa9ff5eed70050ded2849f47bf959d956850ce929851f0d8115f635b105ee2e4e15d04b2454bf6f4fadf034b10403119cd8e3b92fcc5b"

public func MTCheckIsSafePrime(_ provider: EncryptionProvider, _ number: Data, _ keychain: MTKeychain) -> Bool {
    let digits = hex(number)
    let key = "isPrimeSafe_" + digits
    if let cached = keychain.number(forKey: key, group: "primes") {
        return cached.boolValue
    }
    guard number.count == 256, let first = number.first, first & 0x80 != 0 else {
        return false
    }
    if digits == knownPrime {
        return true
    }
    let result = pc_big_is_safe_prime([UInt8](number), number.count)
    keychain.setObject(NSNumber(value: result), forKey: key, group: "primes")
    return result
}

public func MTCheckMod(_ provider: EncryptionProvider, _ number: Data, _ g: UInt32, _ keychain: MTKeychain) -> Bool {
    let key = "isPrimeModSafe_\(hex(number))_\(g)"
    if let cached = keychain.number(forKey: key, group: "primes") {
        return cached.boolValue
    }
    func remainder(_ divisor: UInt32) -> UInt32 {
        return number.reduce(0) { ($0 << 8 | UInt32($1)) % divisor }
    }
    let result: Bool
    switch g {
    case 2: result = remainder(8) == 7
    case 3: result = remainder(3) == 2
    case 4: result = true
    case 5: result = [1, 4].contains(remainder(5))
    case 6: result = [19, 23].contains(remainder(24))
    case 7: result = [3, 5, 6].contains(remainder(7))
    default: result = false
    }
    keychain.setObject(NSNumber(value: result), forKey: key, group: "primes")
    return result
}
