import ClientSecurity
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientLock {
    static let field = "coldStartLock.passcode"

    let vault: ClientVault
    let screen: Screen
    let locked: ValuePromise<Bool>
    let enabled: ValuePromise<Bool>
    private(set) var isLocked = false
    private unowned let app: ClientApp
    private let queue = DispatchQueue(label: "client.passcode", qos: .userInitiated)
    private let idle = ClientIdle()
    private let settings = MetaDisposable()
    private var autolock = ClientAutolock()
    private var timeout: TimeInterval?
    private var watching: ClientTimer?
    private var counting: ClientTimer?
    private var manager: AccountManager<TelegramAccountManagerTypes>?
    private var isVerifying = false
    private var isRejected = false
    private var isDrawn = true

    init(_ app: ClientApp, vault: ClientVault) throws {
        (self.app, self.vault) = (app, vault)
        locked = ValuePromise(vault.passcode != nil, ignoreRepeated: true)
        enabled = ValuePromise(vault.passcode != nil, ignoreRepeated: true)
        screen = try app.screen("passcode.coldstart", background: "#cfdfe9|#0e1621", state: ["look": ["bubbled": true, "sameColors": false]], libraries: { _ in })
        screen.submitted = { [weak self] _, _ in self?.submit() }
        screen.emitted = { [weak self] name, arguments in
            guard name == "command" else { return name == "start" }
            arguments.first?.asString == "reset" ? self?.forget() : self?.submit()
            return true
        }
        screen.settled = { [weak self] in
            self?.isDrawn = true
            if self?.screen.editing == false { self?.screen.focus(on: Self.field) }
            return false
        }
        Desktop.admits = { [weak self] in self?.admits() ?? true }
    }

    deinit { settings.dispose() }

    var hasPasscode: Bool { vault.passcode != nil }

    func attach(_ manager: AccountManager<TelegramAccountManagerTypes>) {
        self.manager = manager
        settings.set((passcodeSettingsView(manager) |> deliverOnMainQueue).start(next: { [weak self] in
            self?.timeout = $0.timeout.map(TimeInterval.init)
            self?.watch()
        }))
        refresh()
    }

    func refresh() {
        enabled.set(hasPasscode)
        app.show(["lockable": .bool(hasPasscode)])
        watch()
        guard let manager else { return }
        let challenge = vault.challenge
        let _ = manager.transaction { $0.setAccessChallengeData(challenge) }.start()
    }

    func lock() {
        guard hasPasscode, !isLocked else { return }
        (isLocked, isRejected, isDrawn) = (true, false, false)
        locked.set(true)
        watch()
        app.cover(true)
        screen.setText(Self.field, "")
        count()
    }

    func run<T>(_ work: @escaping (ClientVault) -> T, _ done: @escaping (T) -> Void) {
        queue.async { [vault] in
            let result = work(vault)
            DispatchQueue.main.async { done(result) }
        }
    }

    private func submit() {
        let passcode = screen.text(Self.field)
        guard isLocked, !isVerifying, !passcode.isEmpty else { return }
        isVerifying = true
        publish()
        run({ $0.unlock(passcode) }) { [weak self] in self?.finish($0) }
    }

    private func finish(_ answer: ClientVault.Answer) {
        isVerifying = false
        isRejected = answer == .rejected
        screen.setText(Self.field, "")
        guard answer == .accepted else { return count() }
        isLocked = false
        locked.set(false)
        watch()
        count()
        app.cover(false)
    }

    private func count() {
        publish()
        counting = isLocked && vault.wait > 0 ? ClientTimer(1, repeats: false) { [weak self] in self?.count() } : nil
    }

    private func publish() {
        screen.show(["lock": ["coldStart": .bool(manager == nil), "touchId": false, "verifying": .bool(isVerifying), "recovery": .null, "canRetry": false, "rejected": .bool(isRejected), "wait": .int(vault.wait)]])
    }

    private func forget() {
        app.ask(ClientDialog(text: app.strings.localized("Passcode.LockController.EraseConfirmation"), ok: app.strings.localized("Passcode.LockController.LogOutAndErase"), destructive: true), by: .lock) { [weak self] in
            guard let self, $0 == "ok" else { return }
            self.isVerifying = true
            self.publish()
            self.run({ vault in (try? ClientEraser.begin(vault.root)) != nil }) { [weak self] in self?.erased($0) }
        }
    }

    private func erased(_ done: Bool) {
        guard !done else { return app.leave() }
        isVerifying = false
        publish()
        app.ask(ClientDialog(text: app.strings.localized("Passcode.LockController.EraseFailed"), single: true), by: .lock) { _ in }
    }

    private func admits() -> Bool {
        idle.touched()
        check(idle: 0)
        return isDrawn
    }

    private func watch() {
        guard hasPasscode, !isLocked, timeout != nil else {
            watching = nil
            return autolock.restart()
        }
        watching = watching ?? ClientTimer(ClientAutolock.interval, repeats: true) { [weak self] in self?.idle.read { [weak self] in self?.check(idle: $0) } }
    }

    func check(idle: TimeInterval) {
        if watching != nil, autolock.expired(after: timeout, idle: idle) { lock() }
    }
}
