import TelegramRust

enum PasscodeStrengthEstimator {
    static func level(_ passcode: String) -> Int {
        let text = Array(passcode.utf8)
        var level: UInt8 = 0
        _ = telegram_passcode_level(0, text, text.count, &level, 1)
        return Int(level)
    }

    static func bits(_ passcode: String) -> Double {
        let text = Array(passcode.utf8)
        var bits = 0.0
        _ = telegram_passcode_bits(0, text, text.count, &bits, 8)
        return bits
    }
}
