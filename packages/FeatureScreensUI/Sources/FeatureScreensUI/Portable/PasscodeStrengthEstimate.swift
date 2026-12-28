import Foundation
import TelegramRust

enum PasscodeStrengthEstimator {
    private static func measure(_ kind: UInt64, _ passcode: String) -> Double {
        let bytes = Array(passcode.utf8)
        var value = 0.0
        guard telegram_passcode_strength(kind, bytes, bytes.count, &value, 8) == TELEGRAM_RUST_DONE else { return 0 }
        return value
    }

    static func level(_ passcode: String) -> Int {
        guard !passcode.isEmpty else { return 0 }
        return Int(measure(1, passcode))
    }

    static func bits(_ passcode: String) -> Double {
        guard !passcode.isEmpty else { return 0 }
        return measure(0, passcode)
    }
}
