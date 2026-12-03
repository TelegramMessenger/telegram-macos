import AppKit
import TGUIKit
import InputDataUI
import PasscodeUI
import BuildConfig
import Postbox
import TelegramCore

enum PasscodeScene {
    static func checkNavigation() -> Bool {
        Bootstrap.install()
        PasscodeLoomScreens.register()
        let window = Window(contentRect: NSRect(x: -14000, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        InputDataUIHooks.install(.init(checkSendingAbility: { _ in false }, mainWindow: { [weak window] in window! },
                                       detectExternalURL: { _ in nil },
                                       loomEnvironment: { _ in NavigationBackendScreenScene.modalEnvironment }))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("screen-lab-passcode-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let code = "Round2Passcode41"
        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in
            DatabaseDeviceKey.available(Data(repeating: 42, count: 32))
        }, owner: true)
        AppEncryptionParameters.setTransactionResolver { "" }
        defer {
            AppEncryptionParameters.setTransactionResolver { nil }
            AppEncryptionParameters.setDeviceKeyProvider(nil, owner: false)
        }
        let encryption = AppEncryptionParameters(path: directory.path)
        guard encryption.decrypt() != nil, encryption.change(code) else {
            print("navigation passcode: could not install the fixture passcode")
            return false
        }

        let manager = AccountManager<TelegramAccountManagerTypes>(
            basePath: directory.appendingPathComponent("accounts-metadata").path, isTemporary: false,
            isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
            accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {})
        )
        return NavigationBackendScreenScene.check("passcode") {
            NavigationBackendScreenScene.withNavigation(in: window) { navigation in
                func failure(_ phase: String) -> Bool {
                    print("passcode: \(phase)")
                    return false
                }
                let deferral = PasscodeLockDeferral()
                var unlocks = 0
                var deferredActions = 0
                guard let lock = PasscodeLockController(manager, useTouchId: false, onUnlock: {
                    unlocks += 1
                    navigation.view.isHidden = false
                    deferral.updateLocked(false)
                }) as? LoomModalController else { return failure("could not build the lock screen") }
                defer { closeAllModals(window: window) }
                let page = ViewController()
                page.readyOnce()
                navigation.push(page, true, style: .push)
                guard navigation.controller === page, navigation.isLocked else { return failure("push did not start") }
                showModal(with: lock, for: window, isOverlay: true, animated: false)
                navigation.view.isHidden = true
                deferral.updateLocked(true)
                guard deferral.deferWhileLocked({ deferredActions += 1 }),
                      Measure.spin(until: { hasModals(window) && !navigation.isLocked }),
                      navigation.view.isHidden, navigation.controller === page, deferredActions == 0 else { return failure("lock overlay or deferral did not settle") }
                lock.screen.set("code", .string("incorrect"))
                guard lock.screen.handle("submit") else { return failure("wrong passcode submit was not handled") }
                Measure.pump(1.2)
                guard unlocks == 0, hasModals(window), navigation.view.isHidden else { return failure("wrong passcode dismissed the lock") }
                lock.screen.set("code", .string(code))
                guard lock.screen.handle("submit") else { return failure("correct passcode submit was not handled") }
                guard Measure.spin(until: { unlocks == 1 && !hasModals(window) }) else {
                    return failure("unlock did not complete (callbacks \(unlocks), overlay \(hasModals(window)))")
                }
                guard !navigation.view.isHidden, deferredActions == 1, navigation.controller === page else {
                    return failure("unlock did not restore navigation or run the deferred action")
                }
                navigation.back(animated: false)
                return navigation.stackCount == 1
            }
        }
    }
}
