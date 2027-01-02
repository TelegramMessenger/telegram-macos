import TelegramRust

public func callRule(_ operation: UInt8, _ input: [UInt8]) -> [UInt8] {
    let message = [operation] + input
    guard let answer = telegram_helper_rules(0, message, message.count).bytes else { preconditionFailure() }
    return answer
}

public func littleEndian<Word: FixedWidthInteger>(_ value: Word) -> [UInt8] {
    (0 ..< Word.bitWidth / 8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

public func littleEndianWord(_ bytes: ArraySlice<UInt8>) -> UInt64 {
    bytes.reversed().reduce(0) { $0 << 8 | UInt64($1) }
}
