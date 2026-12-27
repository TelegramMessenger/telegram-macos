import Foundation
import PlatformServices
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
#endif

enum StartArrival { case link(String), files([URL]) }

enum StartLinks {
    static func hold(_ folder: URL, links: [String], openLinks: @escaping ([String]) -> Void, openFiles: @escaping ([String]) -> Void = { _ in }, shown: @escaping () -> Void = {}, warn: (String) -> Void) throws -> (lock: PlatformFileLock, listener: AnyObject?) {
        let path = folder.appendingPathComponent("lock").path
        #if os(Linux) || os(Windows)
        var lock = try PlatformFileLock.hold(path)
        if lock == nil {
            guard !LinkHandover.send(links, to: folder.path) else { throw TelegramStart.LinksHandedOver() }
            lock = try PlatformFileLock.hold(path)
        }
        guard let lock else { throw StartAccounts.AlreadyRunning() }
        let listener = LinkHandover(folder: folder.path, received: { openLinks($0); shown() }, receivedFiles: openFiles)
        if listener == nil { warn("Links and files can't reach this copy of Telegram, because it can't listen for them in \(folder.path)") }
        return (lock, listener)
        #else
        guard let lock = try PlatformFileLock.hold(path) else { throw StartAccounts.AlreadyRunning() }
        return (lock, nil)
        #endif
    }

    static func handOver(files: [String], to folder: URL) throws -> Bool {
        #if os(Linux) || os(Windows)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard try PlatformFileLock.hold(folder.appendingPathComponent("lock").path) == nil else { return false }
        switch LinkHandover.sendFiles(files, to: folder.path) {
        case .delivered: return true
        case let .refused(refusal): throw TelegramStart.ShareRefused(description: TelegramStart.describe(refusal))
        case .noAnswer: throw StartAccounts.AlreadyRunning()
        }
        #else
        return false
        #endif
    }
}
