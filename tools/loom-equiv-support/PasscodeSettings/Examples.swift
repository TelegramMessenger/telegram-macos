import LoomCore
import PasscodeSettingsFixture

func passcodeSettingsExamples() -> [ScreenExample] {
    func sample(_ name: String, hasPasscode: Bool = true, timeout: Int32? = nil,
                biometric: Bool = false, useTouchId: Bool = false, walletAvailable: Bool = true,
                protection: PasscodeWalletProtection? = nil, walletBiometricsAvailable: Bool = false) -> ScreenExample {
        let data = PasscodeSettingsFixture.record(hasPasscode: hasPasscode, timeout: timeout,
                                                  biometric: biometric, useTouchId: useTouchId,
                                                  walletAvailable: walletAvailable, walletProtection: protection,
                                                  walletBiometricsAvailable: walletBiometricsAvailable)
        return ScreenExample(name: name, functions: ["passcodeSettings.state": data],
                             events: ["timeoutPicked": [.int(Int(timeout ?? -1))]], orderedTapTargets: true)
    }

    let disabled = PasscodeWalletProtection(enabled: false, biometricsEnabled: false)
    let enabled = PasscodeWalletProtection(enabled: true, biometricsEnabled: false)
    let enrolled = PasscodeWalletProtection(enabled: true, biometricsEnabled: true)
    return [
        ScreenExample(name: "loading", functions: ["passcodeSettings.state": .record(["ready": .bool(false)])]),
        sample("no-passcode", hasPasscode: false),
        sample("no-wallet-or-biometrics", walletAvailable: false),
        sample("wallet-read-only", biometric: true, useTouchId: true, walletBiometricsAvailable: true),
        sample("wallet-disabled-with-biometrics", protection: disabled, walletBiometricsAvailable: true),
        sample("wallet-disabled-but-enrolled", protection: .init(enabled: false, biometricsEnabled: true)),
        sample("wallet-enabled-no-biometric-hardware", protection: enabled),
        sample("wallet-enabled-with-biometric-hardware", protection: enabled, walletBiometricsAvailable: true),
        sample("wallet-already-enrolled", protection: enrolled),
    ] + [Int32.min, -1, 0, 1, 59, 60, 300, 3599, 3600, 18000, 86399, 86400, Int32.max].map { timeout in
        sample("timeout-\(timeout)", timeout: timeout, biometric: true, walletAvailable: false)
    }
}
