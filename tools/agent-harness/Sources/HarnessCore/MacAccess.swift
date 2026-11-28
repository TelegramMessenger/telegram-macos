import ApplicationServices
import Foundation

public enum MacAccess {
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    public static var isTrusted: Bool {
        return AXIsProcessTrusted()
    }

    public static func prompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public static func wait(timeout: TimeInterval, interval: TimeInterval = 0.5, check: () -> Bool = { MacAccess.isTrusted }) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !check() {
            guard Date() < deadline else {
                return false
            }
            Thread.sleep(forTimeInterval: interval)
        }
        return true
    }
}
