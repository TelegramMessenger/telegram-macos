import ClientSecurity
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientPasscode {
    private let lock: ClientLock
    private let manager: AccountManager<TelegramAccountManagerTypes>

    init(_ lock: ClientLock, manager: AccountManager<TelegramAccountManagerTypes>) { (self.lock, self.manager) = (lock, manager) }

    var isSet: Signal<Bool, NoError> { lock.enabled.get() }

    var state: Signal<Value, NoError> {
        combineLatest(isSet, passcodeSettingsView(manager)) |> map { isSet, settings in
            ["ready": true, "hasPasscode": .bool(isSet), "timeout": settings.timeout.map { .int(Int($0)) } ?? .null, "biometric": false, "useTouchId": false, "walletAvailable": false, "walletProtection": .null, "walletBiometricsAvailable": false]
        }
    }

    func perform(_ request: LoomActionRequest.Fields, _ call: LoomCall) -> Bool {
        let screen = call.origin as? Screen
        func text(_ name: String) -> String { screen?.text("passcode." + name) ?? "" }
        switch request {
        case let .setPasscodeTimeout(seconds): let _ = updatePasscodeSettings(manager) { $0.withUpdatedTimeout(seconds > 0 ? Int32(clamping: seconds) : nil) }.start()
        case .measurePasscode: call.send("measured", [.int(PasscodeStrengthEstimator.level(text("new")))])
        case let .checkNewPasscode(event, confirmed): call.send(event, [.bool(text("new").isEmpty), .bool(text("again").isEmpty), .bool(text("new") != text("again")), false, .bool(confirmed)])
        case let .verifyCurrentPasscode(event):
            let current = text("current")
            lock.run({ $0.unlock(current) }) { call.send(event, [.bool($0 != .rejected)]) }
        case let .applyPasscode(event, _): apply(screen?.value("mode").asString ?? "", current: text("current"), next: text("new")) { call.send(event, [.string($0), .int($1)]) }
        default: return false
        }
        return true
    }

    private func apply(_ mode: String, current: String, next: String, _ done: @escaping (String, Int) -> Void) {
        lock.run({ vault -> Result<ClientVault.Answer, Error> in
            Result {
                switch mode {
                case "change": return try vault.change(current, to: next)
                case "disable": return try vault.disable(current)
                default:
                    try vault.enable(next)
                    return .accepted
                }
            }
        }) { [lock] result in
            lock.refresh()
            switch result {
            case .success(.accepted): done("saved", 0)
            case .success(.rejected): done("invalidCode", 0)
            case let .success(.waiting(seconds)): done("cooldown", seconds)
            case .failure: done("failed", 0)
            }
        }
    }
}

extension ClientPages {
    func openPasscode(_ state: [String: Value]) {
        let titles = ["change": "PasscodeController.Change.Title", "disable": "PasscodeController.Disable.Title"]
        push(Self.passcode, state, title: titles[state["mode"]?.asString ?? ""] ?? "", done: "Navigation.Done", focus: ["current", "new"])
    }
}
