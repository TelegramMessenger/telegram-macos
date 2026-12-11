import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Localization
import TelegramContext
import TelegramUtils
import TelegramTheme
import AlertsUI
import LoomCore
import LoomTelegram

enum GlobalAutoremoveLoomLibrary {
    private final class Store {
        let promise: ValuePromise<Int32?>
        var value: Int32? {
            didSet { promise.set(value) }
        }

        init(_ value: Int32?) {
            self.value = value
            self.promise = ValuePromise(value, ignoreRepeated: true)
        }
    }

    static func make(context: any AccountContextProtocol, privacy: AccountPrivacySettings?, updated: @escaping (Int32, Bool) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.globalAutoremove])
        let store = Store(privacy?.messageAutoremoveTimeout)

        libraries.implementSource("globalAutoremove.current") { _, _, update in
            let disposable = DisposableSet()
            disposable.add(store.promise.get().start(next: { value in
                update(.record(["seconds": value.map { .int(Int($0)) } ?? .null]))
            }))
            disposable.add((context.engine.privacy.requestAccountPrivacySettings() |> deliverOnMainQueue).start(next: { settings in
                store.value = settings.messageAutoremoveTimeout
            }))
            return {
                disposable.dispose()
                if let value = store.value {
                    updated(value, true)
                }
            }
        }

        libraries.implementAction("globalAutoremove.select") { [weak context] args, _ in
            guard let context, let first = args.first, let time = Int32(first.text) else { return }
            let update = { store.value = time }
            if time > 0, (store.value ?? 0) == 0 {
                verifyAlert_button(for: context.window, header: L.globalTimer.confirmTitle, information: L.globalTimer.confirmText(timeIntervalString(Int(time))), ok: L.globalTimer.confirmOk, successHandler: { _ in
                    update()
                })
            } else {
                update()
            }
        }

        libraries.implementAction("globalAutoremove.applyToExisting") { [weak context] _, _ in
            guard let context, let value = store.value else { return }
            AppActions.perform(.settingsShowApplyAutoremoveToExisting, context, (value, { peerIds in
                _ = context.engine.peers.setChatMessageAutoremoveTimeouts(peerIds: peerIds, timeout: value).start()
                DispatchQueue.main.async {
                    _ = showModalSuccess(for: context.window, icon: theme.icons.successModalProgress, delay: 1.5).start()
                }
                return .complete()
            }))
        }

        libraries.implementAction("globalAutoremove.commit") { args, _ in
            guard let value = store.value else { return }
            updated(value, args.first == .bool(true))
        }

        return libraries
    }
}
