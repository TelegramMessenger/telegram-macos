import Foundation
import FoundationUtils
import SwiftSignalKit
import TelegramContext

public enum LowDiskSpace {
    private static let checkInterval: Double = 30 * 60, warningInterval: TimeInterval = 3 * 60 * 60, enoughGigabytes: UInt64 = 5
    private static let lastWarning = Atomic<TimeInterval?>(value: nil)

    public static func warn<Context: AccountContextProtocol>(in context: Context, when isReady: Signal<Bool, NoError>, freeGigabytes: @escaping () -> UInt64? = { freeSystemGigabytes() }) -> Disposable {
        let check: Signal<UInt64?, NoError> = deferred { .single(freeGigabytes()) } |> runOn(.concurrentDefaultQueue())
        let checks = (check |> then(.complete() |> suspendAwareDelay(checkInterval, queue: .concurrentDefaultQueue()))) |> restart
        return warnings(checks, isReady: isReady, last: lastWarning).start(next: { [weak context] space in
            if let context { showOutOfMemoryWarning(freeSpace: space, context: context) }
        })
    }

    static func warnings(_ checks: Signal<UInt64?, NoError>, isReady: Signal<Bool, NoError>, last: Atomic<TimeInterval?>, now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) -> Signal<UInt64, NoError> {
        combineLatest(queue: .mainQueue(), checks, isReady) |> mapToSignal { space, isReady in
            guard isReady, let space, space < enoughGigabytes else { return .complete() }
            let time = now()
            if let previous = last.with({ $0 }), previous + warningInterval >= time { return .complete() }
            _ = last.swap(time)
            return .single(space)
        }
    }
}
