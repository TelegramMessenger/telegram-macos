import TelegramRust

@_spi(QRCode) public struct QRCodeVersion {
    private static let all = (1 ... 40).compactMap(QRCodeVersion.init(known:))
    private static let maskPeriod = 12
    private static let tables = (telegram_qr_tables(0, [], 0).bytes ?? []).map { Int($0) }
    public static let formats = (0 ..< 32).map { tables[$0 * 2] | tables[$0 * 2 + 1] << 8 }

    public let number: Int
    public let size: Int
    public let centers: [Int]
    private let levels: [Int]

    private init?(known number: Int) {
        guard let numbers = telegram_qr_version(UInt64(number), [], 0).bytes?.map({ Int($0) }) else { return nil }
        (self.number, size, levels, centers) = (number, numbers[0], Array(numbers[1 ..< 9]), Array(numbers[9...]))
    }

    public init?(_ number: Int) {
        guard let version = Self.all.first(where: { $0.number == number }) else { return nil }
        self = version
    }

    public func blocks(_ level: Int) -> (count: Int, checkLength: Int) { (levels[level * 2], levels[level * 2 + 1]) }

    public static func isMasked(_ x: Int, _ y: Int, _ mask: Int) -> Bool {
        tables[formats.count * 2 + (mask * maskPeriod + y % maskPeriod) * maskPeriod + x % maskPeriod] == 1
    }
}

@_spi(QRCode) public enum QRCodeCorrection {
    public static func divisor(_ degree: Int) -> [UInt8] { telegram_qr_divisor(UInt64(degree), [], 0).bytes ?? [] }

    public static func remainder(_ data: [UInt8], _ divisor: [UInt8]) -> [UInt8] {
        let input = divisor + data
        var result = [UInt8](repeating: 0, count: divisor.count)
        _ = telegram_qr_remainder(0, input, input.count, &result, result.count)
        return result
    }
}
