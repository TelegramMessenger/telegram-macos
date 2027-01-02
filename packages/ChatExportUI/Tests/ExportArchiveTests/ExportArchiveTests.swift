import XCTest
@testable import ExportArchive

final class ExportArchiveTests: XCTestCase {
    private var workspace: URL!
    private let fastIterations = 100

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory.appendingPathComponent("ExportArchiveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workspace = workspace {
            try? FileManager.default.removeItem(at: workspace)
        }
    }

    private func directory(_ name: String) throws -> URL {
        let url = workspace.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeSampleTree(into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("<div class=\"message\">hello</div>\n".utf8).write(to: folder.appendingPathComponent("messages.html"))
        try Data().write(to: folder.appendingPathComponent("empty.txt"))
    }

    private func stagingEntries(_ root: URL) -> [String] {
        return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { $0.hasPrefix("staging-") }
    }

    func testSecureRandomBytesAndPasswordBridge() throws {
        XCTAssertEqual(try ExportPassword.secureRandomBytes(0), [])
        XCTAssertEqual(try ExportPassword.secureRandomBytes(1).count, 1)
        let random = try ExportPassword.secureRandomBytes(4_096)
        XCTAssertEqual(random.count, 4_096)
        XCTAssertGreaterThan(Set(random).count, 200)
        XCTAssertNotEqual(try ExportPassword.secureRandomBytes(16), try ExportPassword.secureRandomBytes(16))
        let first = try ExportPassword.generate()
        let second = try ExportPassword.generate()
        XCTAssertEqual(first.count, 10)
        XCTAssertEqual(second.count, 10)
        XCTAssertNotEqual(first, second)
    }

    func testNeutralBaseNameAndDefaultParameters() throws {
        XCTAssertEqual(EncryptedWebExport.defaultIterations, 600_000)
        XCTAssertEqual(EncryptedWebExport.defaultChunkSize, 4 * 1024 * 1024)
        var components = DateComponents()
        components.year = 2026
        components.month = 11
        components.day = 4
        components.hour = 3
        components.minute = 7
        let date = Calendar.current.date(from: components)!
        XCTAssertEqual(EncryptedWebExport.neutralBaseName(date: date), "Telegram Export 2026-11-04 03.07")
        let capacity = try XCTUnwrap(EncryptedWebExport.availableCapacity(workspace))
        XCTAssertGreaterThan(capacity, 0)
    }

    func testWebExportWriteBridgeHappyPathAndErrors() throws {
        let source = try directory("staging/Export")
        try writeSampleTree(into: source)
        let destination = try directory("out")
        let password = try ExportPassword.generate()
        var partials: [URL?] = []
        var reports: [Double] = []
        let url = try EncryptedWebExport.write(
            folder: source,
            destinationDirectory: destination,
            baseName: "Telegram Export 2026-11-14 03.50",
            password: password,
            removesSourceFiles: false,
            chunkSize: 4096,
            iterations: fastIterations,
            onPartial: { partials.append($0) },
            isCancelled: { false },
            progress: { reports.append($0) }
        )
        XCTAssertEqual(url.lastPathComponent, "Telegram Export 2026-11-14 03.50")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: url.path)), [EncryptedWebExport.viewerFileName, EncryptedWebExport.dataFolderName])
        XCTAssertEqual(partials.count, 2)
        XCTAssertNotNil(partials.first ?? nil)
        XCTAssertNil(partials.last ?? URL(fileURLWithPath: "/"))
        XCTAssertEqual(reports.first, 0)
        XCTAssertEqual(reports.last, 1)

        XCTAssertThrowsError(try EncryptedWebExport.write(folder: source, destinationDirectory: destination, baseName: "Telegram Export", password: "", iterations: fastIterations, isCancelled: { false }, progress: { _ in })) { error in
            XCTAssertEqual(error as? ExportArchiveError, .invalidPassword)
        }
        XCTAssertThrowsError(try EncryptedWebExport.write(folder: source, destinationDirectory: destination, baseName: "Telegram Export", password: password, iterations: fastIterations, availableCapacity: { _ in 100 * 1024 * 1024 }, isCancelled: { false }, progress: { _ in })) { error in
            guard case let .insufficientSpace(_, available)? = error as? ExportArchiveError else {
                return XCTFail("\(error)")
            }
            XCTAssertEqual(available, 100 * 1024 * 1024)
        }
        XCTAssertThrowsError(try EncryptedWebExport.write(folder: source, destinationDirectory: destination, baseName: "Telegram Export", password: password, iterations: fastIterations, isCancelled: { true }, progress: { _ in })) { error in
            XCTAssertEqual(error as? ExportArchiveError, .cancelled)
        }
        let missing = workspace.appendingPathComponent("missing", isDirectory: true)
        XCTAssertThrowsError(try EncryptedWebExport.write(folder: missing, destinationDirectory: destination, baseName: "Telegram Export", password: password, iterations: fastIterations, isCancelled: { false }, progress: { _ in })) { error in
            XCTAssertEqual(error as? ExportArchiveError, .notADirectory(missing.path))
        }
    }

    func testExportJobBridgeHappyPathAndFailureOutcomes() throws {
        let root = workspace.appendingPathComponent("ExportStaging.noindex", isDirectory: true)
        let destination = try directory("Downloads")
        let password = try ExportPassword.generate()
        let outcome = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "ChatExport_Test", password: password, chunkSize: 8192, iterations: fastIterations, isCancelled: { false }, produce: { folder in
            return (try? self.writeSampleTree(into: folder)) != nil
        }, progress: { _ in })
        guard case let .exported(url) = outcome else {
            return XCTFail("\(outcome)")
        }
        XCTAssertTrue(url.lastPathComponent.hasPrefix("Telegram Export "))
        XCTAssertEqual(stagingEntries(root), [])

        XCTAssertEqual(EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Empty", password: "", isCancelled: { false }, produce: { _ in
            XCTFail("must not export without a password")
            return true
        }, progress: { _ in }), .failed(.invalidPassword))

        let failed = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Failed", password: password, iterations: fastIterations, isCancelled: { false }, produce: { _ in
            return false
        }, progress: { _ in })
        XCTAssertEqual(failed, .exportFailed)

        let cancelled = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Cancelled", password: password, iterations: fastIterations, isCancelled: { true }, produce: { _ in
            return false
        }, progress: { _ in })
        XCTAssertEqual(cancelled, .cancelled)

        let stagingError = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: destination, folderName: "Nothing", password: password, iterations: fastIterations, isCancelled: { false }, produce: { _ in
            return true
        }, progress: { _ in })
        guard case let .stagingFailed(error) = stagingError, case .notADirectory = error else {
            return XCTFail("\(stagingError)")
        }

        let missing = workspace.appendingPathComponent("does-not-exist", isDirectory: true)
        let missingDestination = EncryptedExportJob.run(stagingRoot: root, destinationDirectory: missing, folderName: "Missing", password: password, iterations: fastIterations, isCancelled: { false }, produce: { folder in
            return (try? self.writeSampleTree(into: folder)) != nil
        }, progress: { _ in })
        guard case let .failed(destError) = missingDestination, case .io(_, _, ENOENT) = destError else {
            return XCTFail("\(missingDestination)")
        }
        XCTAssertEqual(stagingEntries(root), [])
    }

    func testStagingDirectoryBridgeLifecycleAndSweep() throws {
        let root = workspace.appendingPathComponent("Container/ExportStaging.noindex", isDirectory: true)
        let staging = try ExportStagingDirectory.create(in: root)
        XCTAssertTrue(staging.name.hasPrefix("staging-"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.url.path))
        let crashed = root.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: crashed, withIntermediateDirectories: true)
        try Data().write(to: crashed.appendingPathComponent(".lock"))
        let removed = ExportStagingDirectory.sweep(root: root)
        XCTAssertEqual(removed, [crashed.lastPathComponent])
        XCTAssertFalse(FileManager.default.fileExists(atPath: crashed.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.url.path))
        staging.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.url.path))
    }

    func testErrorPredicates() {
        let full = ExportArchiveError.io(operation: "write", path: "/tmp/a", code: ENOSPC)
        XCTAssertTrue(full.isDiskFull)
        XCTAssertFalse(full.isPermissionDenied)
        XCTAssertEqual(full.path, "/tmp/a")
        let denied = ExportArchiveError.io(operation: "open", path: "/tmp/b", code: EACCES)
        XCTAssertTrue(denied.isPermissionDenied)
        XCTAssertFalse(denied.isDiskFull)
        XCTAssertNil(ExportArchiveError.invalidPassword.path)
    }

    #if os(Windows)
    func testNativePaths() {
        func native(_ path: String) -> String {
            return String(decoding: ExportFiles.extendedPath(path).dropLast(), as: UTF16.self)
        }
        XCTAssertEqual(native("C:/Users/Alice/./a//b/../Чат"), "\\\\?\\C:\\Users\\Alice\\a\\Чат")
        XCTAssertEqual(native("//server/share/a.txt"), "\\\\?\\UNC\\server\\share\\a.txt")
        XCTAssertEqual(native("\\\\?\\D:\\a"), "\\\\?\\D:\\a")
    }
    #endif
}
