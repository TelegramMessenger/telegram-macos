import TelegramRust

func walletRule(_ operation: UInt8, _ message: some Sequence<UInt8>, handle: UInt64 = 0) -> [UInt8]? {
    let input = [operation] + Array(message)
    return telegram_helper_rules(handle, input, input.count).bytes
}

package func serverTransactionMessageHash(id: String) -> String? {
    walletRule(66, id.utf8).map { String(decoding: $0, as: UTF8.self) }
}

package func walletNormalizedTransactionHash(_ value: String) -> String? {
    walletRule(67, value.utf8).map { String(decoding: $0, as: UTF8.self) }
}

package func walletTransactionHashesMatch(_ lhs: String?, _ rhs: String?) -> Bool {
    guard let lhs, let rhs else { return false }
    var message: [UInt8] = []
    message.append(counted: lhs.utf8)
    message.append(contentsOf: rhs.utf8)
    return walletRule(68, message) == [1]
}

package func walletCollectibleGiftSlug(name: String) -> String? {
    walletRule(69, name.utf8).map { String(decoding: $0, as: UTF8.self) }
}

package func walletRecoveryWords(_ value: String) -> [String] {
    guard let bytes = walletRule(64, value.utf8) else { return [] }
    var reader = TelegramRustReader(bytes)
    return (0 ..< (reader.count() ?? 0)).compactMap { _ in reader.string() }
}

package func walletMismatchedWords(_ words: [String], phrase: [String], asked: [Int]) -> Set<Int> {
    var message: [UInt8] = []
    for list in [words, phrase] {
        message.append(littleEndian: UInt32(list.count))
        for word in list { message.append(counted: word.utf8) }
    }
    for index in asked { message.append(littleEndian: Int64(index)) }
    var reader = TelegramRustReader(walletRule(65, message) ?? [])
    // An unreadable answer marks every field.
    guard let count = reader.items(of: 4) else { return Set(words.indices) }
    return Set((0 ..< count).compactMap { _ in reader.count() })
}
