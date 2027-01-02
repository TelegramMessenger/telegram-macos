import Foundation
import TelegramRust

enum PasscodeStrengthEstimator {
    static func level(_ passcode: String) -> Int {
        guard !passcode.isEmpty else { return 0 }
        let bytes = Array(passcode.utf8)
        var value = 0.0
        guard telegram_passcode_strength(1, bytes, bytes.count, &value, 8) == TELEGRAM_RUST_DONE else { return 0 }
        return Int(value)
    }
}
