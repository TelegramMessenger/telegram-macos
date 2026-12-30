import TelegramRust

enum DigestStep: UInt64 {
    case signingPublicKey, sign, signingSharedSecret, agreementPublicKey, agreementSharedSecret, counterMode, encryptChain, decryptChain, hash

    func answer(_ parts: [ArraySlice<UInt8>], count: Int) -> [UInt8]? {
        var input: [UInt8] = []
        input.reserveCapacity(parts.reduce(0) { $0 + $1.count })
        for part in parts { input += part }
        defer { input.overwrite(with: 0) }
        var output = [UInt8](repeating: 0, count: count)
        return telegram_digests_compute(rawValue, input, input.count, &output, count) == TELEGRAM_RUST_DONE ? output : nil
    }
}
