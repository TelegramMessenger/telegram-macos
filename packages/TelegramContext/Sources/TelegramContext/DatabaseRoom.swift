import Foundation
import FoundationUtils
import sqlcipher
import SwiftSignalKit

/// Keeps what the databases write while the disk is full.
///
/// SQLite answers a write without room by dropping its whole transaction, and the messages in it were gone. Every database of the app writes to its log first,
/// so a write to a log that finds no room first gets the reserve, a file that is there only to be deleted then, and after that waits for room on the queue of its database.
/// The reserve lets the app go on for a while, so that its cache can be cleared.
public enum DatabaseRoom {
    private typealias Methods = UnsafeMutablePointer<sqlite3_io_methods>

    private static let name: StaticString = "waits-for-room"
    private static let system = sqlite3_vfs_find(nil)
    private static let log = Atomic<Methods?>(value: nil)
    private static let fullPipe = ValuePipe<Void>()
    private static let reserve = Atomic<URL?>(value: nil)

    /// A write has found no room.
    public static var full: Signal<Void, NoError> { fullPipe.signal() }

    /// Call it before the first database opens.
    public static func keep(in folder: URL) {
        _ = files
        let file = folder.appendingPathComponent("database-reserve")
        _ = reserve.swap(file)
        Queue.concurrentBackgroundQueue().async {
            guard !FileManager.default.fileExists(atPath: file.path), let free = freeSystemGigabytes(at: folder.path), free > 0 else { return }
            // Random, because some file systems store zeros in no room at all.
            let block = (0 ..< 1 << 14).map { _ in UInt64.random(in: 0 ... .max) }.withUnsafeBytes { Data($0) }
            try? (0 ..< 128).reduce(into: Data()) { data, _ in data.append(block) }.write(to: file)
        }
    }

    private static let files: UnsafeMutablePointer<sqlite3_vfs>? = {
        guard let system else { return nil }
        let files = UnsafeMutablePointer<sqlite3_vfs>.allocate(capacity: 1)
        files.initialize(to: system.pointee)
        files.pointee.zName = UnsafeRawPointer(name.utf8Start).assumingMemoryBound(to: CChar.self)
        files.pointee.xOpen = { _, name, file, flags, openedFlags in
            let result = DatabaseRoom.system!.pointee.xOpen(DatabaseRoom.system, name, file, flags, openedFlags)
            if result == SQLITE_OK, flags & SQLITE_OPEN_WAL != 0, let file { file.pointee.pMethods = UnsafePointer(DatabaseRoom.waiting(file.pointee.pMethods)) }
            return result
        }
        sqlite3_vfs_register(files, 1)
        return files
    }()

    /// The methods of a log: the first ones wait, the second ones are the system's.
    private static func waiting(_ methods: UnsafePointer<sqlite3_io_methods>) -> Methods? {
        log.modify { known in
            if let known { return known }
            let waiting = Methods.allocate(capacity: 2)
            waiting.initialize(repeating: methods.pointee, count: 2)
            waiting.pointee.xWrite = { file, bytes, count, offset in
                let write = { file!.pointee.pMethods[1].xWrite(file, bytes, count, offset) }
                var result = write()
                guard result == SQLITE_FULL else { return result }
                if let reserve = DatabaseRoom.reserve.swap(nil) { try? FileManager.default.removeItem(at: reserve) }
                DatabaseRoom.fullPipe.putNext(())
                result = write()
                while result == SQLITE_FULL {
                    Thread.sleep(forTimeInterval: 0.5)
                    result = write()
                }
                return result
            }
            return waiting
        }
    }
}
