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
    private static let full: [Int32] = [
        1 * 24 * 60 * 60,
        2 * 24 * 60 * 60,
        3 * 24 * 60 * 60,
        4 * 24 * 60 * 60,
        5 * 24 * 60 * 60,
        6 * 24 * 60 * 60,
        7 * 24 * 60 * 60,
        14 * 24 * 60 * 60,
        21 * 24 * 60 * 60,
        1 * 30 * 24 * 60 * 60,
        3 * 30 * 24 * 60 * 60,
        180 * 24 * 60 * 60,
        365 * 24 * 60 * 60
    ]

    private static let short: [Int32] = [
        0,
        1 * 24 * 60 * 60,
        7 * 24 * 60 * 60,
        1 * 30 * 24 * 60 * 60
    ]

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
            disposable.add(store.promise.get().start(next: { update(.int(Int($0 ?? -1))) }))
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

        libraries.implementSource("globalAutoremove.timers") { _, _, update in
            let disposable = store.promise.get().start(next: { current in
                var times = short
                if let current, !times.contains(current) {
                    times.append(current)
                    times.sort(by: <)
                }
                update(.list(times.map { .record(["value": .int(Int($0)), "title": .string(title($0))]) }))
            })
            return { disposable.dispose() }
        }

        libraries.implement("globalAutoremove.title") { args in
            guard let seconds = args.first?.asInt else { return .string("") }
            return .string(title(Int32(clamping: seconds)))
        }

        libraries.implement("globalAutoremove.customTimers") { _ in
            .list(full.map { .record(["title": .string(timeIntervalString(Int($0))), "id": .string(String($0))]) })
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

    private static func title(_ seconds: Int32) -> String {
        seconds > 0 ? timeIntervalString(Int(seconds)) : ""
    }
}
