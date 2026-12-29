import Foundation
import PlatformServices
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
#endif

enum StartArrival { case link(String), files([URL]) }

enum StartLinks {
    static func hold(_ folder: URL, links: [String], files: [String] = [], openLinks: @escaping ([String]) -> Void, openFiles: @escaping ([String]) -> Void = { _ in }, shown: @escaping () -> Void = {}, activationToken: @escaping (String) -> Void = { _ in }, warn: (String) -> Void) throws -> (lock: PlatformFileLock, listener: AnyObject?) {
        let lock = try acquire(folder, links: links, files: files)
        #if os(Linux) || os(Windows)
        #if os(Linux)
        let listener = LinkHandover(folder: folder.path, received: { openLinks($0); shown() }, receivedFiles: openFiles, receivedToken: activationToken)
        #else
        let listener = LinkHandover(folder: folder.path, received: { openLinks($0); shown() }, receivedFiles: openFiles)
        #endif
        if listener == nil { warn("Links and files can't reach this copy of Telegram, because it can't listen for them in \(folder.path)") }
        return (lock, listener)
        #else
        return (lock, nil)
        #endif
    }

    static func acquire(_ folder: URL, links: [String], files: [String]) throws -> PlatformFileLock {
        let path = folder.appendingPathComponent("lock").path
        if let lock = try PlatformFileLock.hold(path) { return lock }
        #if os(Linux) || os(Windows)
        if files.isEmpty, LinkHandover.send(links, to: folder.path) { throw TelegramStart.LinksHandedOver() }
        if !files.isEmpty {
            if !links.isEmpty, !LinkHandover.send(links, to: folder.path) { throw StartAccounts.AlreadyRunning() }
            switch LinkHandover.sendFiles(files, to: folder.path) {
            case .delivered: throw TelegramStart.LinksHandedOver()
            case let .refused(refusal): throw TelegramStart.ShareRefused(description: TelegramStart.describe(refusal))
            #if os(Windows)
            case .noAnswer where links.isEmpty: break
            #endif
            case .noAnswer: throw StartAccounts.AlreadyRunning()
            }
        }
        if let lock = try PlatformFileLock.hold(path) { return lock }
        #endif
        throw StartAccounts.AlreadyRunning()
    }
}
