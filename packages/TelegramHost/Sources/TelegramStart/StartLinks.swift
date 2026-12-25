import Foundation
import PlatformServices
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
#endif

enum StartLinks {
    static func hold(_ folder: URL, links: [String], openLinks: @escaping ([String]) -> Void, warn: (String) -> Void) throws -> (lock: PlatformFileLock, listener: AnyObject?) {
        let path = folder.appendingPathComponent("lock").path
        #if os(Linux) || os(Windows)
        var lock = try PlatformFileLock.hold(path)
        if lock == nil, !links.isEmpty {
            guard !LinkHandover.send(links, to: folder.path) else { throw TelegramStart.LinksHandedOver() }
            lock = try PlatformFileLock.hold(path)
        }
        guard let lock else { throw StartAccounts.AlreadyRunning() }
        let listener = LinkHandover(folder: folder.path, received: openLinks)
        if listener == nil { warn("Links can't reach this copy of Telegram, because it can't listen for them in \(folder.path)") }
        return (lock, listener)
        #else
        guard let lock = try PlatformFileLock.hold(path) else { throw StartAccounts.AlreadyRunning() }
        return (lock, nil)
        #endif
    }
}
