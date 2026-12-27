import Foundation
@testable import Postbox
import sqlcipher
import SwiftSignalKit
import TelegramContext
import XCTest

/// The system's files, except that a log finds no room while `isFull`.
private enum FullDisk {
    static let isFull = Atomic(value: false)
    static let name: StaticString = "full-disk"
    static let system = sqlite3_vfs_find(nil)!
    static let log = UnsafeMutablePointer<sqlite3_io_methods>.allocate(capacity: 2)
    static let install: Void = {
        let files = UnsafeMutablePointer<sqlite3_vfs>.allocate(capacity: 1)
        files.initialize(to: system.pointee)
        files.pointee.zName = UnsafeRawPointer(name.utf8Start).assumingMemoryBound(to: CChar.self)
        files.pointee.xOpen = { _, name, file, flags, openedFlags in
            let result = FullDisk.system.pointee.xOpen(FullDisk.system, name, file, flags, openedFlags)
            guard result == SQLITE_OK, flags & SQLITE_OPEN_WAL != 0, let file else { return result }
            FullDisk.log.initialize(repeating: file.pointee.pMethods.pointee, count: 2)
            FullDisk.log.pointee.xWrite = { file, bytes, count, offset in
                FullDisk.isFull.with { $0 } ? SQLITE_FULL : FullDisk.log[1].xWrite(file, bytes, count, offset)
            }
            file.pointee.pMethods = UnsafePointer(FullDisk.log)
            return result
        }
        sqlite3_vfs_register(files, 1)
    }()
}

final class DatabaseRoomTests: XCTestCase {
    private let queue = Queue(name: "DatabaseRoomTests"), table = ValueBoxTable(id: 1000, keyType: .int64, compactValuesOnCreation: false)
    private var box: SqliteValueBox?
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DatabaseRoomTests-" + UUID().uuidString)
    private let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: .init(data: Data(repeating: 1, count: 32))!, salt: .init(data: Data(repeating: 2, count: 16))!)

    override func setUpWithError() throws {
        FullDisk.install
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        DatabaseRoom.keep(in: folder)
    }

    override func tearDown() {
        _ = FullDisk.isFull.swap(false)
        close()
        try? FileManager.default.removeItem(at: folder)
    }

    private func open() {
        queue.sync {
            box = SqliteValueBox(basePath: folder.path, queue: queue, isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, encryptionParameters: encryption, upgradeProgress: { _ in })
        }
        XCTAssertNotNil(box)
    }

    private func close() {
        queue.sync {
            box?.internalClose()
            box = nil
        }
    }

    private func key(_ number: Int64) -> ValueBoxKey {
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: number)
        return key
    }

    func testWhatIsWrittenWithoutRoomIsKeptWhenThereIsRoomAgain() {
        let reserve = folder.appendingPathComponent("database-reserve").path
        wait(for: [expectation(for: NSPredicate { _, _ in FileManager.default.fileExists(atPath: reserve) }, evaluatedWith: nil)], timeout: 30)
        let written = expectation(description: "written"), full = expectation(description: "full"), isWritten = Atomic(value: false)
        let warning = DatabaseRoom.full.start(next: { full.fulfill() })
        defer { warning.dispose() }

        open()
        _ = FullDisk.isFull.swap(true)
        queue.async { [self] in
            for number in Int64(0) ..< 3 {
                box?.begin()
                box?.set(table, key: key(number), value: MemoryBuffer(data: Data("message \(number)".utf8)))
                box?.commit()
            }
            _ = isWritten.swap(true)
            written.fulfill()
        }
        wait(for: [full], timeout: 10)
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertFalse(isWritten.with { $0 })
        XCTAssertFalse(FileManager.default.fileExists(atPath: reserve))

        _ = FullDisk.isFull.swap(false)
        wait(for: [written], timeout: 10)
        close()
        open()
        var kept: [String?] = []
        queue.sync { kept = (0 ..< 3).map { number in box?.get(table, key: key(number)).map { String(decoding: $0.makeData(), as: UTF8.self) } } }
        XCTAssertEqual(kept, ["message 0", "message 1", "message 2"])
    }
}
