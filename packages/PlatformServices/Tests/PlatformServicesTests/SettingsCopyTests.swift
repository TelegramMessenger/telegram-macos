import Foundation
@testable import PlatformServices
import XCTest
#if canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

final class SettingsCopyTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")
    private var file: URL { root.appendingPathComponent("telegram.plist") }
    private var folder: URL { root.appendingPathComponent("telegram.saved") }
    private var saved: URL { folder.appendingPathComponent("settings.plist") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func values(_ url: URL) -> [String: Int]? {
        (try? Data(contentsOf: url)).flatMap { try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) } as? [String: Int]
    }

    private func write(_ values: [String: Int], to url: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: url)
    }

    private func save(_ changes: [String: Int?], to copy: SettingsCopy? = nil, cutAt size: Int? = nil) -> Bool {
        (copy ?? SettingsCopy(of: file)).save {
            var now = values(file) ?? [:]
            for (key, value) in changes { now[key] = value }
            do {
                try write(now, to: file)
                guard let size else { return true }
                try Data(contentsOf: file).prefix(size).write(to: file)
                return false
            } catch {
                return false
            }
        }
    }

    func testRemovedSettingsTakeTheirCopyAlong() throws {
        XCTAssertTrue(save(["first": 1]))
        XCTAssertNotNil(values(saved))
        XCTAssertTrue(SettingsCopy(of: file).remove())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
        XCTAssertTrue(SettingsCopy(of: file).remove())
    }

    func testRemovingSettingsTakesTheFileOfFoundationAlong() throws {
        let older = root.appendingPathComponent("older.plist")
        try write(["first": 1], to: older)
        XCTAssertTrue(save(["second": 2]))
        XCTAssertTrue(SettingsCopy(of: file, foundationFile: older).remove())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testRemovingSettingsKeepsOtherFilesInTheFolder() throws {
        XCTAssertTrue(save(["first": 1]))
        let other = folder.appendingPathComponent("other")
        try Data([1]).write(to: other)
        XCTAssertTrue(SettingsCopy(of: file).remove())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["other"])
        XCTAssertEqual(try Data(contentsOf: other), Data([1]))
    }

    func testAWriteThatIsCutShortLeavesTheSettingsAsTheyWere() {
        XCTAssertTrue(save(["first": 1]))
        for size in [0, 40, 200] {
            XCTAssertFalse(save(["second": size], cutAt: size))
            XCTAssertEqual(values(file), ["first": 1])
        }
        XCTAssertTrue(save(["second": 2]))
        XCTAssertEqual(values(file), ["first": 1, "second": 2])
    }

    func testAnIncompleteFileComesBackAtTheNextStart() throws {
        XCTAssertTrue(save(["first": 1, "second": 2]))
        let whole = try Data(contentsOf: file)
        for size in [0, 1, 40, whole.count / 2, whole.count - 12] {
            XCTAssertTrue(save([:]))
            try whole.prefix(size).write(to: file)
            XCTAssertTrue(SettingsCopy(of: file).restore(), "\(size)")
            XCTAssertEqual(values(file), ["first": 1, "second": 2], "\(size)")
        }
    }

    func testAnIncompleteFileComesBackBeforeTheNextSave() throws {
        XCTAssertTrue(save(["first": 1]))
        XCTAssertTrue(save([:]))
        try Data().write(to: file)
        XCTAssertTrue(save(["second": 2]))
        XCTAssertEqual(values(file), ["first": 1, "second": 2])
    }

    func testAnIncompleteFileWithoutACopyIsLeftAsItIs() throws {
        try Data("broken".utf8).write(to: file)
        XCTAssertFalse(SettingsCopy(of: file).restore())
        XCTAssertEqual(try Data(contentsOf: file), Data("broken".utf8))
        XCTAssertTrue(SettingsCopy(of: file).save {
            XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
            return true
        })
        XCTAssertTrue(save(["first": 1]))
        XCTAssertEqual(values(file), ["first": 1])
    }

    func testAnIncompleteFileNeverReplacesTheCopy() throws {
        XCTAssertTrue(save(["first": 1]))
        XCTAssertTrue(save([:]))
        for size in [0, 40] {
            try Data(contentsOf: file).prefix(size).write(to: file)
            XCTAssertTrue(SettingsCopy(of: file).save {
                XCTAssertEqual(values(saved), ["first": 1])
                XCTAssertEqual(values(file), ["first": 1])
                return true
            })
        }
    }

    func testRestoringTwiceChangesNothing() throws {
        XCTAssertTrue(save(["first": 1]))
        XCTAssertTrue(save([:]))
        try Data().write(to: file)
        XCTAssertTrue(SettingsCopy(of: file).restore())
        let whole = try Data(contentsOf: file)
        XCTAssertEqual(try Data(contentsOf: saved), whole)
        XCTAssertFalse(SettingsCopy(of: file).restore())
        XCTAssertEqual(try Data(contentsOf: file), whole)
    }

    func testACopyIsAsNewAsTheFileAfterEachSave() throws {
        XCTAssertTrue(save(["first": 1]))
        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: file))
        XCTAssertTrue(save(["second": 2]))
        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: file))
    }

    func testAnUnchangedFileIsNotCopiedAgain() throws {
        XCTAssertTrue(save(["first": 1]))
        let time = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: saved.path)
        XCTAssertTrue(SettingsCopy(of: file).save { true })
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: saved.path)[.modificationDate] as? Date, time)
    }

    func testAFolderThatStaysLockedDoesNotStopASave() throws {
        XCTAssertTrue(save(["first": 1]))
        let held = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { [folder] in
            _ = PlatformRegularFiles().withLockedDirectory(folder.path) {
                held.signal()
                done.wait()
            }
            ended.signal()
        }
        held.wait()
        defer {
            done.signal()
            ended.wait()
        }
        XCTAssertTrue(save(["second": 2]))
        XCTAssertEqual(values(file), ["first": 1, "second": 2])
        XCTAssertEqual(values(saved), ["first": 1])
        try Data().write(to: file)
        XCTAssertTrue(SettingsCopy(of: file).restore())
        XCTAssertEqual(values(file), ["first": 1])
        XCTAssertEqual(values(saved), ["first": 1])
    }

    func testADeletedFileStaysDeleted() throws {
        XCTAssertTrue(save(["first": 1]))
        try FileManager.default.removeItem(at: file)
        XCTAssertFalse(SettingsCopy(of: file).restore())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(save(["second": 2]))
        XCTAssertEqual(values(file), ["second": 2])
        XCTAssertEqual(values(saved), ["second": 2])
    }

    func testValuesOfADeletedFileDoNotComeBackAfterAFailedSave() throws {
        XCTAssertTrue(save(["first": 1]))
        XCTAssertTrue(save(["second": 2]))
        try FileManager.default.removeItem(at: file)
        XCTAssertFalse(save(["third": 3], cutAt: 0))
        XCTAssertNil(values(file))
        XCTAssertTrue(save(["third": 3]))
        XCTAssertEqual(values(file), ["third": 3])
    }

    func testAWholeFileIsNewerThanTheCopy() throws {
        XCTAssertTrue(save(["first": 1, "second": 1]))
        try write(["first": 2], to: file)
        XCTAssertFalse(SettingsCopy(of: file).restore())
        XCTAssertEqual(values(file), ["first": 2])
        XCTAssertFalse(save(["third": 3], cutAt: 0))
        XCTAssertEqual(values(file), ["first": 2])
    }

    func testTwoRunningCopiesKeepEachOthersValues() {
        let one = SettingsCopy(of: file), two = SettingsCopy(of: file)
        XCTAssertTrue(save(["shared": 1, "one": 1], to: one))
        XCTAssertTrue(save(["shared": 2, "two": 2], to: two))
        XCTAssertFalse(save(["one": 3], to: one, cutAt: 0))
        XCTAssertEqual(values(file), ["shared": 2, "one": 1, "two": 2])
    }

    func testManySavesAtOnceKeepEverySavedValue() {
        let copies = (0 ..< 4).map { _ -> SettingsCopy in
            var copy = SettingsCopy(of: file)
            copy.lockAttempts = 2000
            return copy
        }
        DispatchQueue.concurrentPerform(iterations: 60) { index in
            XCTAssertEqual(save(["\(index)": index], to: copies[index % 4], cutAt: index % 5 == 0 ? index : nil), index % 5 != 0)
        }
        XCTAssertEqual(values(file), Dictionary(uniqueKeysWithValues: (0 ..< 60).filter { $0 % 5 != 0 }.map { ("\($0)", $0) }))
    }

    func testSettingsAreSavedWhenTheCopyCannotBeStored() throws {
        XCTAssertTrue(save(["first": 1]))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("settings.new"), withIntermediateDirectories: false)
        XCTAssertTrue(save(["second": 2]))
        XCTAssertTrue(save(["third": 3]))
        XCTAssertEqual(values(file), ["first": 1, "second": 2, "third": 3])
    }

    func testAWriterWithoutTheLockMustRetryTheMerge() throws {
        var copy = SettingsCopy(of: file)
        XCTAssertTrue(copy.save { copy.write(["first": 1]) })
        copy.lockAttempts = 0
        XCTAssertFalse(copy.save(requiresLock: true) { XCTFail("unlocked"); return true })
        XCTAssertEqual(values(file), ["first": 1])
    }

    func testWithoutAnySettingThereIsNoFile() {
        let copy = SettingsCopy(of: file)
        XCTAssertTrue(copy.save { copy.write([:]) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(copy.write(["first": 1]))
        XCTAssertEqual(values(file), ["first": 1])
        XCTAssertTrue(copy.write([:]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testWithoutAFolderForTheCopyTheSettingsAreStillSaved() throws {
        try Data().write(to: folder)
        XCTAssertTrue(save(["first": 1]))
        XCTAssertEqual(values(file), ["first": 1])
    }

    #if os(Windows)
    func testAHeldFileIsNotReplacedAndItsCopyStays() throws {
        for sharing in [0, FILE_SHARE_WRITE | FILE_SHARE_DELETE] {
            XCTAssertTrue(save(["first": 1]))
            let held = try hold(file, sharing: sharing)
            XCTAssertFalse(SettingsCopy(of: file).save { XCTFail("written"); return true })
            CloseHandle(held)
            XCTAssertEqual([values(file), values(saved)], [["first": 1], ["first": 1]])
        }
    }

    func testASaveAndAStartWaitForAHeldFile() throws {
        try write(["first": 1], to: file)
        for hasCopy in [false, true] {
            XCTAssertEqual(FileManager.default.fileExists(atPath: saved.path), hasCopy)
            try release(hold(file), after: 0.3)
            XCTAssertTrue(SettingsCopy(of: file).restore())
            XCTAssertFalse(SettingsCopy(of: file).restore())
            try release(hold(file), after: 0.3)
            XCTAssertTrue(save(["second": 2]))
            XCTAssertEqual([values(file), values(saved)], [["first": 1, "second": 2], ["first": 1, "second": 2]])
        }
    }

    func testNobodyCanCloseTheFileToOthersWhileItIsWritten() throws {
        XCTAssertTrue(save(["first": 1]))
        func isRefused() -> Bool { (try? hold(file, sharing: FILE_SHARE_WRITE | FILE_SHARE_DELETE)).map { !CloseHandle($0) } ?? true }
        XCTAssertTrue(SettingsCopy(of: file).save(write: isRefused))
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)
        XCTAssertTrue(SettingsCopy(of: file).save(write: isRefused))
        XCTAssertFalse(isRefused())
    }

    func testAHeldCopyIsBroughtBackLater() throws {
        XCTAssertTrue(save(["first": 1]))
        try Data().write(to: file)
        let held = try hold(saved)
        XCTAssertFalse(SettingsCopy(of: file).save { XCTFail("written"); return true })
        CloseHandle(held)
        XCTAssertTrue(save(["second": 2]))
        XCTAssertEqual(values(file), ["first": 1, "second": 2])
    }
    #else
    private func allow(_ mode: Int, _ urls: URL...) throws {
        for url in urls { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }
    }

    func testSettingsAreSavedWhenTheFolderOfTheCopyIsReadOnly() throws {
        XCTAssertTrue(save(["first": 1]))
        try allow(0o555, folder)
        defer { try? allow(0o755, folder) }
        XCTAssertTrue(save(["second": 2]))
        XCTAssertTrue(save(["third": 3]))
        XCTAssertEqual(values(file), ["first": 1, "second": 2, "third": 3])
    }

    func testACopyThatCannotBeMovedBackIsWrittenIntoTheFile() throws {
        XCTAssertTrue(save(["first": 1]))
        XCTAssertTrue(save([:]))
        try Data().write(to: file)
        try allow(0o555, folder, root)
        defer { try? allow(0o755, root, folder) }
        XCTAssertTrue(save(["second": 2]))
        XCTAssertTrue(save(["third": 3]))
        XCTAssertEqual(values(file), ["first": 1, "second": 2, "third": 3])
    }

    func testAFileThatCannotBeReadIsNotReplaced() throws {
        try XCTSkipIf(geteuid() == 0, "root reads every file")
        XCTAssertTrue(save(["first": 1]))
        try write(["first": 2], to: file)
        try allow(0, file)
        XCTAssertFalse(SettingsCopy(of: file).restore())
        XCTAssertFalse(SettingsCopy(of: file).save { XCTFail("written"); return true })
        try allow(0o600, file)
        XCTAssertEqual(values(file), ["first": 2])
    }

    func testACopyThatCannotBeBroughtBackIsNeverReplaced() throws {
        try XCTSkipIf(geteuid() == 0, "root writes every file")
        XCTAssertTrue(save(["first": 1]))
        XCTAssertTrue(save([:]))
        try Data().write(to: file)
        try allow(0o444, file)
        try allow(0o555, root)
        defer { try? allow(0o755, root) }
        for _ in 0 ..< 2 {
            XCTAssertFalse(SettingsCopy(of: file).save { XCTFail("written"); return true })
            XCTAssertFalse(SettingsCopy(of: file).restore())
            XCTAssertEqual(values(saved), ["first": 1])
        }
        try allow(0o755, root)
        XCTAssertTrue(SettingsCopy(of: file).restore())
        XCTAssertEqual(values(file), ["first": 1])
    }

    func testOnlyTheOwnerCanReadTheCopyAndARestoredFile() throws {
        func mode(_ url: URL) throws -> Int? { (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue }
        XCTAssertTrue(save(["first": 1]))
        XCTAssertTrue(save(["second": 2]))
        XCTAssertEqual(try mode(folder), 0o700)
        XCTAssertEqual(try mode(saved), 0o600)
        try Data().write(to: file)
        XCTAssertTrue(SettingsCopy(of: file).restore())
        XCTAssertEqual(try mode(file), 0o600)
    }

    func testALinkedFileStaysALink() throws {
        let link = root.appendingPathComponent("link.plist")
        XCTAssertTrue(save(["first": 1]))
        XCTAssertTrue(save([:]))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        try Data().write(to: file)
        XCTAssertTrue(SettingsCopy(of: link).restore())
        XCTAssertEqual(values(file), ["first": 1])
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), file.path)
        XCTAssertFalse(SettingsCopy(of: link).remove())
        XCTAssertEqual(values(file), ["first": 1])
    }
    #endif

    #if canImport(Glibc)
    func testAnInterruptedWriteLeavesTheWholePreviousFile() throws {
        let copy = SettingsCopy(of: file)
        XCTAssertTrue(copy.save { copy.write(["first": 1]) })
        try withFileSizeLimit(1000) {
            XCTAssertFalse(copy.write(["second": String(repeating: "x", count: 5000)]))
            XCTAssertEqual(values(file), ["first": 1])
        }
    }

    func testNothingIsWrittenWhileThereIsNoSpaceForTheCopy() throws {
        let text = ["text": String(repeating: "x", count: 5000)]
        XCTAssertTrue(save(["first": 1]))
        try PropertyListSerialization.data(fromPropertyList: text, format: .xml, options: 0).write(to: file)
        try withFileSizeLimit(1000) {
            XCTAssertFalse(SettingsCopy(of: file).save { XCTFail("written"); return true })
        }
        XCTAssertEqual(values(saved), ["first": 1])
        XCTAssertTrue(SettingsCopy(of: file).save { true })
        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: file))
    }
    #endif
}

#if os(Windows)
extension XCTestCase {
    func hold(_ url: URL, sharing: Int32 = 0) throws -> HANDLE {
        let handle = CreateFileW(Array(url.path.utf16) + [0], GENERIC_READ, DWORD(sharing), nil, DWORD(OPEN_EXISTING), 0, nil)
        guard let handle, handle != INVALID_HANDLE_VALUE else { throw CocoaError(.fileReadNoPermission) }
        return handle
    }

    func release(_ held: HANDLE, after delay: TimeInterval) {
        let address = UInt(bitPattern: held)
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { CloseHandle(HANDLE(bitPattern: address)) }
    }
}
#endif

#if canImport(Glibc)
extension XCTestCase {
    func withFileSizeLimit(_ bytes: Int, _ body: () throws -> Void) throws {
        let handler = signal(SIGXFSZ, SIG_IGN), resource = __rlimit_resource_t(RLIMIT_FSIZE.rawValue)
        var limit = rlimit()
        XCTAssertEqual(getrlimit(resource, &limit), 0)
        var short = limit
        short.rlim_cur = rlim_t(bytes)
        XCTAssertEqual(setrlimit(resource, &short), 0)
        defer {
            setrlimit(resource, &limit)
            signal(SIGXFSZ, handler)
        }
        try body()
    }
}
#endif
