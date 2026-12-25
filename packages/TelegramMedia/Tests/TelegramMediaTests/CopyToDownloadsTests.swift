import Foundation
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import XCTest

final class CopyToDownloadsTests: XCTestCase {
    private let manager = FileManager.default
    private let names = ["photo.jpg", "README", "Кэш 動画.tar.gz", String(repeating: "я", count: 125) + ".txt"]

    func testDownloadKeepsWhatAnotherProgramStagesAndLeavesNothing() throws {
        try checkDownloads(in: [manager.temporaryDirectory])
    }

    #if os(Linux)
    func testDownloadReachesAFolderOutsideTheTemporaryVolume() throws {
        try checkDownloads(in: otherVolumes())
    }

    private func otherVolumes() throws -> [URL] {
        let name = UUID().uuidString, probe = manager.temporaryDirectory.appendingPathComponent(name)
        try Data().write(to: probe)
        defer { try? manager.removeItem(at: probe) }
        let others = ["/dev/shm", "/var/tmp", manager.currentDirectoryPath].map { URL(fileURLWithPath: $0) }.filter { folder in
            let moved = folder.appendingPathComponent(name)
            guard rename(probe.path, moved.path) != 0 else { return rename(moved.path, probe.path) != 0 }
            return errno == EXDEV
        }
        guard !others.isEmpty else { throw XCTSkip("needs a second volume") }
        return others
    }
    #endif

    private func checkDownloads(in parents: [URL]) throws {
        ensureTestTempBox()
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { Postbox.sharedQueue.sync { try? manager.removeItem(at: root) } }
        initializeAccountManagement()
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        let opened = openPostbox(basePath: root.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        let postbox = try read(opened |> mapToSignal { result -> Signal<Postbox, NoError> in if case let .postbox(postbox) = result { return .single(postbox) }; return .complete() })
        for (number, parent) in parents.enumerated() {
            let folder = parent.appendingPathComponent(UUID().uuidString)
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? manager.removeItem(at: folder) }
            let others = [".download", ".automatic-download"].map { folder.appendingPathComponent("." + (Bundle.main.bundleIdentifier ?? "Telegram") + $0) }
            for other in others {
                try manager.createDirectory(at: other, withIntermediateDirectories: false)
                try Data("other program".utf8).write(to: other.appendingPathComponent(names[0]))
            }
            try read(updateMediaDownloadSettingsInteractively(postbox: postbox) { $0.withUpdatedDownloadFolder(folder.path) })
            for (index, name) in names.enumerated() {
                let file = makeTestFile(id: Int64(number * names.count + index + 1), attributes: [.FileName(fileName: name)])
                postbox.mediaBox.storeResourceData(file.resource.id, data: Data(name.utf8), synchronous: true)
                XCTAssertEqual(try read(copyToDownloads(file, postbox: postbox, automatic: index % 2 == 0)), folder.appendingPathComponent(name).path)
                XCTAssertEqual(try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8), name)
            }
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), (names + others.map(\.lastPathComponent)).sorted(), parent.path)
            for other in others { XCTAssertEqual(try? String(contentsOf: other.appendingPathComponent(names[0]), encoding: .utf8), "other program", other.path) }
        }
    }

    private func read<T>(_ signal: Signal<T, NoError>) throws -> T {
        var value: T?
        let request = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0 })
        defer { request.dispose() }
        XCTAssertTrue(waitUntil { value != nil })
        return try XCTUnwrap(value)
    }
}
