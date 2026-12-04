import LoomCore
@testable import PasscodeFixture

func passcodeExamples() -> [ScreenExample] {
    let reserved = AppEncryptionParameters.defaultKey()
    let longCode = String(repeating: "a", count: 256)
    let rtlCode = FixtureDomain.strings[3] + " \u{1F510}"

    func example(_ name: String, mode: PasscodeMode = .install, modeName: String = "install", code: String = "", repeatCode: String = "", protection: Bool? = nil, state: [String: Value] = [:], events: [String: [Value]] = [:], validCurrent: Bool = true, result: String? = nil) -> ScreenExample {
        let slots: [String: Value] = [
            "interactive": true, "mode": .string(modeName), "codeLength": .int(code.utf16.count), "againLength": .int(repeatCode.utf16.count),
        ]
        var inputs: [String: [Value]] = ["appear": [], "done": []]
        if mode == .install || mode == .change { inputs["input"] = ["new", .int(code.utf16.count)] }
        return ScreenExample(
            name: name, state: slots.merging(state) { _, value in value }, functions: ["motion.reduced": .bool(name == "rtl")],
            events: inputs.merging(events) { _, value in value },
            observedSlots: ["bar", "level", "previous", "currentError", "newError", "repeatError", "busy", "editedDuringRequest", "resetReason", "walletProtectionEnabled"],
            makeLibrary: { _ in
                let libraries = passcodeFixture(mode, protection, ["passcode.new": code, "passcode.again": repeatCode])
                libraries.implementAction("passcode.verifyCurrent") { args, call in call.send(args[0].text, [.bool(validCurrent)]) }
                if let result {
                    libraries.implementAction("passcode.apply") { args, call in call.send(args[0].text, [.string(result), .int(0)]) }
                }
                return libraries
            }
        )
    }

    return [
        example("both-empty"),
        example("empty-new", repeatCode: "x"),
        example("empty-repeat", code: "x"),
        example("different", code: "x", repeatCode: "y"),
        example("reserved", code: reserved, repeatCode: reserved),
        example("reserved-with-empty-repeat", code: reserved),
        example("reserved-and-different", code: reserved, repeatCode: "y"),
        example("matching", code: "x", repeatCode: "x", result: "saved"),
        example("matching-unicode", code: "caf\u{E9}", repeatCode: "cafe\u{301}", result: "saved"),
        example("long", code: longCode, repeatCode: String(longCode.dropLast()), state: ["level": 1]),
        example("rtl", mode: .change, modeName: "change", code: rtlCode, repeatCode: rtlCode, state: ["currentError": .string(rtlCode), "level": 2, "previous": 3]),
        example("install-wallet-failure", code: "x", repeatCode: "x", result: "installedWithoutWalletProtection"),
        example("display-length-is-stale", repeatCode: "x", state: ["codeLength": 8, "againLength": 0]),
        example("lab", code: "y3?W8&bE4g@9", state: ["interactive": false]),
        example("change", mode: .change, modeName: "change", code: "x", repeatCode: "x", protection: true, result: "saved"),
        example("change-invalid", mode: .change, modeName: "change", validCurrent: false),
        example("disable-enabled", mode: .disable, modeName: "disable", protection: true, events: ["applied": ["cooldown", 20]]),
        example("disable-off", mode: .disable, modeName: "disable", protection: false),
        example("disable-unavailable", mode: .disable, modeName: "disable"),
        example("wallet-protection", mode: .walletProtection(enabled: true), modeName: "walletProtection", result: "earlierWalletPasscode"),
        example("wallet-biometrics", mode: .walletBiometrics(enabled: false), modeName: "walletBiometrics", state: ["resetReason": "differentWalletPasscode"],
                events: ["applied": ["differentWalletPasscode", 0], "resetAcknowledged": [true]]),
        example("stale-verification", mode: .change, modeName: "change", state: ["busy": true, "editedDuringRequest": true], events: ["verified": [true]]),
        example("stale-new-check", state: ["busy": true, "editedDuringRequest": true], events: ["checked": [false, false, true, false, true]]),
        example("unknown", modeName: "unknown", state: ["level": 99], events: ["applied": ["unknown", 0], "measured": [99]]),
    ]
}
