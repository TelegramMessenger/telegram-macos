import AccountTestSupport
import InAppSettings
import InputDataUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
@testable import TelegramMedia
import PlatformTestSupport
import XCTest

final class CopyToDownloadsTests: XCTestCase {
    private let manager = FileManager.default
    private let names = ["photo.jpg", "README", "Кэш 動画.tar.gz", String(repeating: "я", count: 125) + ".txt"]

    func testDownloadKeepsWhatAnotherProgramStagesAndLeavesNothing() throws {
        try checkDownloads(in: [manager.temporaryDirectory] + otherVolumes())
    }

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
        try withEngine { engine, root in
            let folder = root.appendingPathComponent("Files")
            try read(updateMediaDownloadSettingsInteractively(engine: engine) { $0.with(\.downloadFolder, folder.path) })
            for index in 1...2 {
                let file = storedFile(index, "report.pdf", Data("report".utf8), in: engine)
                XCTAssertEqual(try read(copyToDownloads(file, engine: engine, automatic: index == 1, home: root.path)), folder.appendingPathComponent("report.pdf").path)
                XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path), ["report.pdf"])
                try manager.removeItem(at: folder)
            }
        }
    }

    func testAFinishedDownloadIsSavedOnceAndAFilmOrAProtectedFileIsNot() throws {
        let chats = try PrivateChats()
        defer { chats.close() }
        try withEngine(chats.engine) { engine, root in
            let folder = root.appendingPathComponent("Files")
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            try read(updateMediaDownloadSettingsInteractively(engine: engine) { $0.with(\.downloadFolder, folder.path) })
            let film = makeTestFile(id: 1, attributes: [.FileName(fileName: "film.mp4"), .Video(duration: 1, size: PixelDimensions(width: 1, height: 1), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let file = makeTestFile(id: 2, attributes: [.FileName(fileName: "report.pdf")]), secret = makeTestFile(id: 3, attributes: [.FileName(fileName: "secret.pdf")])
            let store = DownloadedMediaStoreManagerImpl(engine: engine)
            store.store(.message(message: MessageReference(chats.locked), media: secret))
            for media in [film, file, secret] { engine.resources.storeResourceData(id: EngineMediaResource.Id(media.resource.id), data: Data([1]), synchronous: true) }
            for media in [film, file, file] { store.store(.standalone(media: media)) }
            let saved = folder.appendingPathComponent("report.pdf").path
            XCTAssertTrue(waitUntil { manager.fileExists(atPath: saved) })
            XCTAssertEqual(try read(copyToDownloads(file, engine: engine, automatic: true)), saved)
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path), ["report.pdf"])
            store.store(.message(message: MessageReference(chats.open), media: secret))
            XCTAssertTrue(waitUntil { manager.fileExists(atPath: folder.appendingPathComponent("secret.pdf").path) })
        }
    }

    func testAFileAskedForTwiceAtOnceIsSavedOnce() throws {
        try withEngine { engine, folder in
            try read(updateMediaDownloadSettingsInteractively(engine: engine) { $0.with(\.downloadFolder, folder.path) })
            for (id, automatic) in [(1, false), (2, true)] {
                let file = storedFile(id, "report\(id).pdf", Data(count: 50_000_000), in: engine)
                XCTAssertEqual(Set(try read(combineLatest([automatic, false, false].map { copyToDownloads(file, engine: engine, automatic: $0) }))), [folder.appendingPathComponent("report\(id).pdf").path])
            }
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("report") }.sorted(), ["report1.pdf", "report2.pdf"])
        }
    }

    func testDownloadIsNotSavedWhereItCanNotBe() throws {
        try withEngine { engine, root in
            try checkTemporaryCopy(engine, in: root.appendingPathComponent("missing/Files"), automatic: true)
            XCTAssertFalse(manager.fileExists(atPath: root.appendingPathComponent("missing").path))
        }
    }

    func testOpeningAFileInAReadOnlyFolderUsesOneTemporaryCopy() throws {
        try withEngine { engine, root in
            let locked = root.appendingPathComponent("locked")
            #if os(Windows)
            try manager.createDirectory(at: locked, withIntermediateDirectories: false)
            let unlock = try denyDirectoryWrites(at: locked.path.replacingOccurrences(of: "/", with: "\\"))
            defer { unlock() }
            let probe = locked.appendingPathComponent(".write-probe")
            if (try? Data().write(to: probe)) != nil {
                try? manager.removeItem(at: probe)
                throw XCTSkip("host allows writes into denied directory")
            }
            #else
            try manager.createDirectory(at: locked, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
            defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
            if manager.isWritableFile(atPath: locked.path) { throw XCTSkip("root may write everywhere") }
            #endif
            try checkTemporaryCopy(engine, in: locked, automatic: false)
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: locked.path), [])
        }
    }

    private func checkTemporaryCopy(_ engine: TelegramEngine, in folder: URL, automatic: Bool) throws {
        try read(updateMediaDownloadSettingsInteractively(engine: engine) { $0.with(\.downloadFolder, folder.path) })
        let name = UUID().uuidString + ".pdf"
        let file = storedFile(1, name, Data("report".utf8), in: engine)
        XCTAssertNil(try read(copyToDownloads(file, engine: engine, saveAnyway: !automatic, automatic: automatic)))
        let copy = URL(fileURLWithPath: try XCTUnwrap(read(copyToDownloads(file, engine: engine))))
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "report")
        let files = try manager.subpathsOfDirectory(atPath: copy.deletingLastPathComponent().deletingLastPathComponent().path)
        XCTAssertEqual(files.filter { $0.hasSuffix(name) }.count, 1)
    }

    #if os(Windows)
    func testDownloadWithWindowsBackslashFolderAndReservedNamesIsSaved() throws {
        try withEngine { engine, root in
            let folder = root.appendingPathComponent("Files")
            let backslashFolder = folder.path.replacingOccurrences(of: "/", with: "\\")
            let backslashHome = root.path.replacingOccurrences(of: "/", with: "\\")
            try read(updateMediaDownloadSettingsInteractively(engine: engine) { $0.with(\.downloadFolder, backslashFolder) })
            for (index, (name, expected)) in [("CON.pdf", "_CON.pdf"), ("a:b*?.pdf", "a_b__.pdf"), ("report.pdf. ", "report.pdf")].enumerated() {
                let file = storedFile(index + 1, name, Data(name.utf8), in: engine)
                let saved = try XCTUnwrap(try read(copyToDownloads(file, engine: engine, automatic: index == 0, home: backslashHome)))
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
        try withEngine { engine, root in
            let folder = root.appendingPathComponent("Files")
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            try read(updateMediaDownloadSettingsInteractively(engine: engine) { $0.with(\.downloadFolder, folder.path) })
            for (index, (name, expected)) in [("a\u{378}.pdf", "file.pdf"), ("b\u{1FAFF}.pdf", "file (1).pdf"), ("c.p\u{378}df", "file")].enumerated() {
                let file = storedFile(index + 1, name, Data(name.utf8), in: engine)
                XCTAssertEqual(try read(copyToDownloads(file, engine: engine, automatic: index == 0)), folder.appendingPathComponent(expected).path)
                XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(expected), encoding: .utf8), name)
            }
        }
    }
    #endif

    func testAQuitAsksOnlyWhileASavedFileIsStillDownloading() throws {
        try withEngine { engine, root in
            let platform = Platform.current, toast = LoomToast.presentProvider
            let windows = HeadlessWindows(), window = HeadlessWindow()
            defer { Platform.install(platform); LoomToast.presentProvider = toast }
            windows.update(window) { $0.isOrderedIn = true }
            Platform.install(Platform.headless(windows: windows, filePanels: DesktopFilePanels(startOpen: { _, _, _ in }, startSave: { _, _, panel in panel.complete(.chosen(root.appendingPathComponent("saved"))) })))
            var cancel: (() -> Void)?
            LoomToast.presentProvider = { request, _ in cancel = { request.callback?("") }; return nil }
            let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 5, accessHash: 5, size: 1, fileReference: nil, fileName: nil)
            MediaExport(.standalone(resource: resource), location: .other, from: engine, for: window).save()
            XCTAssertTrue(waitUntil(timeout: 10) { cancel != nil })
            XCTAssertTrue(MediaExport.hasUnfinishedSaves)
            try XCTUnwrap(cancel)()
            XCTAssertFalse(MediaExport.hasUnfinishedSaves)
        }
    }

    private func storedFile(_ id: Int, _ name: String, _ data: Data, in engine: TelegramEngine) -> TelegramMediaFile {
        let file = makeTestFile(id: Int64(id), attributes: [.FileName(fileName: name)])
        engine.resources.storeResourceData(id: EngineMediaResource.Id(file.resource.id), data: data, synchronous: true)
        return file
    }

    private func checkDownloads(in parents: [URL]) throws {
        try withEngine { engine, _ in try checkDownloads(in: parents, engine: engine) }
    }

    private func withEngine(_ opened: TelegramEngine? = nil, _ body: (TelegramEngine, URL) throws -> Void) throws {
        ensureTestTempBox()
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { OfflineAccount.removeAccountDirectory(root) }
        let engine = try opened ?? TelegramEngine(account: OfflineAccount.open(at: root.path).account)
        try withLockdownRule(nil) { try body(engine, root) }
    }

    private func checkDownloads(in parents: [URL], engine: TelegramEngine) throws {
        for (number, parent) in parents.enumerated() {
            let folder = parent.appendingPathComponent(UUID().uuidString)
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? manager.removeItem(at: folder) }
            let others = [".download", ".automatic-download"].map { folder.appendingPathComponent("." + (Bundle.main.bundleIdentifier ?? "Telegram") + $0) }
            for other in others {
                try manager.createDirectory(at: other, withIntermediateDirectories: false)
                try Data("other program".utf8).write(to: other.appendingPathComponent(names[0]))
            }
            try read(updateMediaDownloadSettingsInteractively(engine: engine) { $0.with(\.downloadFolder, folder.path) })
            for (index, name) in names.enumerated() {
                let file = storedFile(number * names.count + index + 1, name, Data(name.utf8), in: engine)
                XCTAssertEqual(try read(copyToDownloads(file, engine: engine, automatic: index % 2 == 0)), folder.appendingPathComponent(name).path)
                XCTAssertEqual(try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8), name)
            }
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), (names + others.map(\.lastPathComponent)).sorted(), parent.path)
            for other in others { XCTAssertEqual(try? String(contentsOf: other.appendingPathComponent(names[0]), encoding: .utf8), "other program", other.path) }
        }
    }
}
