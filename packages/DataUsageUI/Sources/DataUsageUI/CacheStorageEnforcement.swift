import Foundation
import SwiftSignalKit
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

    public static func enforce(folder: String, accountManager: AccountManager<TelegramAccountManagerTypes>, interval: Double = rescanInterval, apply: @escaping (CacheStorageLimits) -> Void) -> Disposable {
        Queue.concurrentBackgroundQueue().async {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where ["jpg", "mov", "mp4"].contains((name as NSString).pathExtension) { try? FileManager.default.removeItem(atPath: folder + "/" + name) }
        }
        let settings = accountManager.sharedData(keys: [SharedDataKeys.cacheStorageSettings])
        |> map { sharedData -> CacheStorageSettings in
            sharedData.entries[SharedDataKeys.cacheStorageSettings]?.get(CacheStorageSettings.self) ?? CacheStorageSettings.defaultSettings
        }
        return limits(settings: settings, rescans: rescans(every: interval, queue: Queue())).start(next: apply)
    }
}
