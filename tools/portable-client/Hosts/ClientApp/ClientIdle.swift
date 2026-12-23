import ClientNative
import ClientPlatform
import Foundation
#if os(Windows)
import PlatformWindows
#elseif os(Linux)
import PlatformLinux
#else
import PlatformServices
#endif

final class ClientIdle {
    #if os(Windows)
    private let provider = WindowsIdleTime(lastInput: {
        let tick = client_last_input()
        return tick < 0 ? nil : UInt32(truncatingIfNeeded: tick)
    }, ticks: { client_ticks() })
    #elseif os(Linux)
    private let provider: LinuxIdleTime
    #else
    private let provider = OwnInput()
    #endif
    private let queue = DispatchQueue(label: "client.idle", qos: .utility)

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        #if os(Linux)
        func known(_ milliseconds: Int64) -> UInt64? { milliseconds < 0 ? nil : UInt64(milliseconds) }
        provider = LinuxIdleTime(isWaylandSession: environment["WAYLAND_DISPLAY"]?.isEmpty == false, mutter: { known(client_idle_mutter()) }, screenSaver: { known(client_idle_screensaver()).map { UInt32(clamping: $0) } })
        #endif
    }

    func touched() { provider.inputReceived() }

    func read(_ done: @escaping (TimeInterval) -> Void) {
        queue.async { [provider] in
            let idle = provider.current
            DispatchQueue.main.async { done(idle) }
        }
    }
}

#if !os(Windows) && !os(Linux)
private final class OwnInput {
    private let lock = NSLock()
    private var last = PlatformClock.now

    var current: TimeInterval { lock.withLock { PlatformClock.now - last } }

    func inputReceived() { lock.withLock { last = PlatformClock.now } }
}
#endif
