import Foundation
import InAppSettings
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramMedia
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

    func testOnlyAFolderInsideTheHomeFolderIsCreatedAgain() throws {
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let home = root.appendingPathComponent("home").path, disk = root.appendingPathComponent("disk").path
        for folder in [home + "/kept", disk] { try manager.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        for (link, target) in [("disk", disk), ("inside", home + "/kept"), ("gone", root.path + "/gone"), ("ejected", root.path + "/ejected/Files")] {
            try createDirectoryLink(atPath: home + "/" + link, to: target)
        }
        try createDirectoryLink(atPath: root.path + "/alias", to: home)
        func isCreated(_ folder: String, standard: String? = nil, isStandard: Bool = false, home: String) -> Bool {
            XCTAssertFalse(manager.fileExists(atPath: folder), folder)
            restoreDownloadFolder(folder, standard: standard ?? (isStandard ? folder : home + "/Downloads"), home: home)
            return manager.fileExists(atPath: folder)
        }
        for folder in ["/a", "/kept/Файлы 1", "/inside/b"] { XCTAssertTrue(isCreated(home + folder, home: home), folder) }
        XCTAssertTrue(isCreated(home + "/c", home: root.path + "/alias"))
        XCTAssertTrue(isCreated(home + "/new/Downloads", isStandard: true, home: home))
        XCTAssertTrue(isCreated(home + "/slash/Downloads/", standard: home + "/slash/Downloads", home: home))
        #if os(Windows)
        let backslashStandard = (home + "/win/Downloads").replacingOccurrences(of: "/", with: "\\")
        XCTAssertTrue(isCreated(backslashStandard, standard: home + "/win/Downloads", home: home.replacingOccurrences(of: "/", with: "\\")))
        let lowerStandard = (home + "/case/Downloads").lowercased().replacingOccurrences(of: "/", with: "\\") + "\\"
        XCTAssertTrue(isCreated(lowerStandard, standard: home + "/case/Downloads", home: home))
        XCTAssertFalse(isCreated(home + "\\missing\\..\\escape", home: home))
        #endif
        for folder in [home + "/no/parent", home + "/disk/a", home + "/gone", home + "/gone/a", home + "/ejected", home + "/../a", home + "/missing/../d", home + "2", disk + "/a", root.path + "/missing/a", ""] {
            XCTAssertFalse(isCreated(folder, home: home), folder)
        }
        for folder in [home + "/disk/new/a", home + "/gone/new/a", disk + "/new/a", root.path + "/missing/new/a", ""] {
            XCTAssertFalse(isCreated(folder, isStandard: true, home: home), folder)
        }
        XCTAssertFalse(isCreated(root.path + "/away/Downloads", isStandard: true, home: root.path + "/away"))
        XCTAssertFalse(isCreated(home + "/emptyHome", home: ""))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.path).sorted(), ["alias", "disk", "home"])
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: disk), [])
    }

    func testDownloadCreatesItsMissingFolder() throws {
        try withPostbox { postbox, root in
            let folder = root.appendingPathComponent("Files")
            try read(updateMediaDownloadSettingsInteractively(postbox: postbox) { $0.withUpdatedDownloadFolder(folder.path) })
            for index in 1...2 {
                let file = makeTestFile(id: Int64(index), attributes: [.FileName(fileName: "report.pdf")])
                postbox.mediaBox.storeResourceData(file.resource.id, data: Data("report".utf8), synchronous: true)
                XCTAssertEqual(try read(copyToDownloads(file, postbox: postbox, automatic: index == 1, home: root.path)), folder.appendingPathComponent("report.pdf").path)
                XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path), ["report.pdf"])
                try manager.removeItem(at: folder)
            }
        }
    }

    func testAFinishedDownloadIsSavedOnceAndAFilmIsNot() throws {
        try withPostbox { postbox, root in
            let folder = root.appendingPathComponent("Files")
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            try read(updateMediaDownloadSettingsInteractively(postbox: postbox) { $0.withUpdatedDownloadFolder(folder.path) })
            let film = makeTestFile(id: 1, attributes: [.FileName(fileName: "film.mp4"), .Video(duration: 1, size: PixelDimensions(width: 1, height: 1), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let file = makeTestFile(id: 2, attributes: [.FileName(fileName: "report.pdf")])
            let store = DownloadedMediaStoreManagerImpl(postbox: postbox)
            for media in [film, file] { postbox.mediaBox.storeResourceData(media.resource.id, data: Data([1]), synchronous: true) }
            for media in [film, file, file] { store.store(.standalone(media: media)) }
            let saved = folder.appendingPathComponent("report.pdf").path
            XCTAssertTrue(waitUntil { manager.fileExists(atPath: saved) })
            XCTAssertEqual(try read(copyToDownloads(file, postbox: postbox, automatic: true)), saved)
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path), ["report.pdf"])
        }
    }

    func testDownloadIsNotSavedWhereItCanNotBe() throws {
        try withPostbox { postbox, root in
            let missing = root.appendingPathComponent("missing/Files"), locked = root.appendingPathComponent("locked")
            #if os(Windows)
            try manager.createDirectory(at: locked, withIntermediateDirectories: false)
            let lockedPath = locked.path.replacingOccurrences(of: "/", with: "\\")
            let unlock = try denyDirectoryWrites(at: lockedPath)
            defer { unlock() }
            #else
            try manager.createDirectory(at: locked, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
            defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
            #endif
            for (index, folder) in [missing, locked].enumerated() {
                if folder == locked {
                    #if os(Windows)
                    let probe = locked.appendingPathComponent(".write-probe")
                    if (try? Data().write(to: probe)) != nil {
                        try? manager.removeItem(at: probe)
                        throw XCTSkip("host allows writes into denied directory")
                    }
                    #else
                    if manager.isWritableFile(atPath: locked.path) { throw XCTSkip("root may write everywhere") }
                    #endif
                }
                try read(updateMediaDownloadSettingsInteractively(postbox: postbox) { $0.withUpdatedDownloadFolder(folder.path) })
                let file = makeTestFile(id: Int64(index + 1), attributes: [.FileName(fileName: "report.pdf")])
                postbox.mediaBox.storeResourceData(file.resource.id, data: Data("report".utf8), synchronous: true)
                XCTAssertNil(try read(copyToDownloads(file, postbox: postbox, automatic: index == 0)))
            }
            XCTAssertFalse(manager.fileExists(atPath: missing.deletingLastPathComponent().path))
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: locked.path), [])
        }
    }

    #if os(Windows)
    func testDownloadWithWindowsBackslashFolderAndReservedNamesIsSaved() throws {
        try withPostbox { postbox, root in
            let folder = root.appendingPathComponent("Files")
            let backslashFolder = folder.path.replacingOccurrences(of: "/", with: "\\")
            let backslashHome = root.path.replacingOccurrences(of: "/", with: "\\")
            try read(updateMediaDownloadSettingsInteractively(postbox: postbox) { $0.withUpdatedDownloadFolder(backslashFolder) })
            for (index, (name, expected)) in [("CON.pdf", "_CON.pdf"), ("a:b*?.pdf", "a_b__.pdf"), ("report.pdf. ", "report.pdf")].enumerated() {
                let file = makeTestFile(id: Int64(index + 1), attributes: [.FileName(fileName: name)])
                postbox.mediaBox.storeResourceData(file.resource.id, data: Data(name.utf8), synchronous: true)
                let saved = try XCTUnwrap(try read(copyToDownloads(file, postbox: postbox, automatic: index == 0, home: backslashHome)))
                XCTAssertEqual(URL(fileURLWithPath: saved).standardizedFileURL, folder.appendingPathComponent(expected).standardizedFileURL)
                XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(expected), encoding: .utf8), name)
            }
        }
    }

    private func denyDirectoryWrites(at path: String) throws -> () -> Void {
        let systemRoot = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
        let icacls = URL(fileURLWithPath: systemRoot + "\\System32\\icacls.exe")
        func run(_ arguments: [String]) throws -> Int32 {
            let process = Process()
            process.executableURL = icacls
            process.arguments = arguments
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        guard try run([path, "/deny", "*S-1-1-0:(OI)(CI)(WD,AD)"]) == 0 else {
            throw XCTSkip("icacls could not deny writes on test directory")
        }
        return { _ = try? run([path, "/remove:d", "*S-1-1-0"]) }
    }
    #endif

    #if os(macOS)
    func testDownloadWithARefusedNameIsSaved() throws {
        try withPostbox { postbox, root in
            let folder = root.appendingPathComponent("Files")
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            try read(updateMediaDownloadSettingsInteractively(postbox: postbox) { $0.withUpdatedDownloadFolder(folder.path) })
            for (index, (name, expected)) in [("a\u{378}.pdf", "file.pdf"), ("b\u{1FAFF}.pdf", "file (1).pdf"), ("c.p\u{378}df", "file")].enumerated() {
                let file = makeTestFile(id: Int64(index + 1), attributes: [.FileName(fileName: name)])
                postbox.mediaBox.storeResourceData(file.resource.id, data: Data(name.utf8), synchronous: true)
                XCTAssertEqual(try read(copyToDownloads(file, postbox: postbox, automatic: index == 0)), folder.appendingPathComponent(expected).path)
                XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(expected), encoding: .utf8), name)
            }
        }
    }
    #endif

    private func checkDownloads(in parents: [URL]) throws {
        try withPostbox { postbox, _ in try checkDownloads(in: parents, postbox: postbox) }
    }

    private func withPostbox(_ body: (Postbox, URL) throws -> Void) throws {
        ensureTestTempBox()
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { Postbox.sharedQueue.sync { try? manager.removeItem(at: root) } }
        initializeAccountManagement()
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 7, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 9, count: 16))))
        let opened = openPostbox(basePath: root.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        let postbox = try read(opened |> mapToSignal { result -> Signal<Postbox, NoError> in if case let .postbox(postbox) = result { return .single(postbox) }; return .complete() })
        try withLockdownRule(nil) { try body(postbox, root) }
    }

    private func checkDownloads(in parents: [URL], postbox: Postbox) throws {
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
