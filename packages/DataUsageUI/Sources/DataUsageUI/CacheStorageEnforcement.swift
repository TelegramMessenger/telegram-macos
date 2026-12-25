import Foundation
import SwiftSignalKit
import Postbox
import TelegramContext
import TelegramCore

public struct CacheStorageLimits: Equatable {
    public let general: Int32
    public let shortLived: Int32
    public let gigabytes: Int32
}

public enum CacheStorageEnforcement {
    public static let shortLivedTimeout: Int32 = 60 * 60
    public static let rescanInterval: Double = 60 * 60

    public static func limits(settings: Signal<CacheStorageSettings, NoError>, rescans: Signal<Int, NoError>) -> Signal<CacheStorageLimits, NoError> {
        let configured = settings
        |> map { CacheStorageLimits(general: $0.defaultCacheStorageTimeout, shortLived: shortLivedTimeout, gigabytes: $0.defaultCacheStorageLimitGigabytes) }
        |> distinctUntilChanged
        return combineLatest(configured, rescans)
        |> map { limits, rescan in
            CacheStorageLimits(general: limits.general, shortLived: limits.shortLived - Int32(rescan % 2), gigabytes: limits.gigabytes)
        }
        |> distinctUntilChanged
    }

    public static func rescans(every interval: Double, queue: Queue) -> Signal<Int, NoError> {
        Signal { subscriber in
            let count = Atomic(value: 0)
            subscriber.putNext(0)
            let timer = SwiftSignalKit.Timer(timeout: interval, repeat: true, completion: {
                subscriber.putNext(count.modify { $0 + 1 })
            }, queue: queue)
            timer.start()
            return ActionDisposable {
                timer.invalidate()
            }
        }
    }

    public static func enforce(mediaBox: MediaBox, accountManager: AccountManager<TelegramAccountManagerTypes>, interval: Double = rescanInterval) -> Disposable {
        let settings = accountManager.sharedData(keys: [SharedDataKeys.cacheStorageSettings])
        |> map { sharedData -> CacheStorageSettings in
            sharedData.entries[SharedDataKeys.cacheStorageSettings]?.get(CacheStorageSettings.self) ?? CacheStorageSettings.defaultSettings
        }
        return limits(settings: settings, rescans: rescans(every: interval, queue: Queue())).start(next: { [weak mediaBox] limits in
            mediaBox?.setMaxStoreTimes(general: limits.general, shortLived: limits.shortLived, gigabytesLimit: limits.gigabytes)
        })
    }

    public static func enforce(_ accounts: OpenAccounts) -> Disposable {
        let folders = accounts.states |> map { state in Dictionary(uniqueKeysWithValues: state.accounts.map { ($0.0, $0.1.postbox.mediaBox) }) }
        return enforce(folders, accountManager: accounts.manager)
    }

    static func enforce(_ folders: Signal<[AccountRecordId: MediaBox], NoError>, accountManager: AccountManager<TelegramAccountManagerTypes>) -> Disposable {
        let running = DisposableDict<AccountRecordId>(), known = Atomic<Set<AccountRecordId>>(value: [])
        let changes = folders.start(next: { folders in
            let old = known.swap(Set(folders.keys))
            old.subtracting(folders.keys).forEach { running.set(nil, forKey: $0) }
            for (id, mediaBox) in folders where !old.contains(id) { running.set(enforce(mediaBox: mediaBox, accountManager: accountManager), forKey: id) }
        })
        return ActionDisposable {
            changes.dispose()
            running.dispose()
        }
    }
}
