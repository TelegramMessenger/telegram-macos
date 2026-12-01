import XCTest
@testable import HarnessCore

final class VMStorageTests: XCTestCase {
    private var root: URL!
    private var elsewhere: URL!
    private var secrets: SecretStore!

    override func setUpWithError() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("vm-storage-\(UUID().uuidString)")
        root = base.appendingPathComponent("AgentHarness", isDirectory: true)
        elsewhere = base.appendingPathComponent("Drive", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        secrets = SecretStore(service: "org.telegram.agent-harness.tests.storage.\(getpid())")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    func testMissingDriveRecognitionSurvivesLocalization() {
        for language in CoreL10n.languages {
            let message = VMStorage.missingMessage(volume: "Drive", language: language)
            XCTAssertTrue(VMStorage.isMissingMessage(message), language)
        }
        XCTAssertFalse(VMStorage.isMissingMessage("Another storage problem"))
    }

    func testPickedFoldersGetOneTeleharnessFolder() {
        XCTAssertEqual(VMStorage.storageRoot(forPicked: URL(fileURLWithPath: "/Volumes/T7")).path, "/Volumes/T7/Dictator VM")
        XCTAssertEqual(VMStorage.storageRoot(forPicked: URL(fileURLWithPath: "/Volumes/T7/Dictator VM")).path, "/Volumes/T7/Dictator VM")
        XCTAssertEqual(VMStorage.storageRoot(forPicked: URL(fileURLWithPath: "/Volumes/T7/Teleharness VM")).path, "/Volumes/T7/Teleharness VM")
        let drive = URL(fileURLWithPath: "/Volumes/T7")
        XCTAssertEqual(VMStorage.storageRoot(forPicked: drive, exists: { $0.lastPathComponent == "Teleharness VM" }).path, "/Volumes/T7/Teleharness VM", "picking the drive again finds the VM that is already there under its former name")
        XCTAssertEqual(VMStorage.storageRoot(forPicked: drive, exists: { _ in true }).path, "/Volumes/T7/Dictator VM")
        XCTAssertEqual(VMStorage.storageRoot(forPicked: drive, exists: { _ in false }).path, "/Volumes/T7/Dictator VM")
        XCTAssertEqual(VMStorage.volumeName(of: URL(fileURLWithPath: "/Volumes/T7/Dictator VM")), "T7")
        XCTAssertNil(VMStorage.volumeRoot(of: URL(fileURLWithPath: "/Users/me/VMs")))
        XCTAssertTrue(VMStorage.matches(volume: URL(fileURLWithPath: "/Volumes/T7"), location: URL(fileURLWithPath: "/Volumes/T7/Dictator VM")))
        XCTAssertFalse(VMStorage.matches(volume: URL(fileURLWithPath: "/Volumes/T"), location: URL(fileURLWithPath: "/Volumes/T7/Dictator VM")))
    }

    func testLocationsAreCheckedForRoomPermissionAndPlace() {
        let home = URL(fileURLWithPath: "/Users/me/Library/Application Support/AgentHarness")
        let drive = URL(fileURLWithPath: "/Volumes/T7/Dictator VM")
        let gb: Int64 = 1 << 30
        XCTAssertEqual(VMStorage.check(target: drive, defaultRoot: home, current: home, writable: true, freeBytes: 100 * gb, neededBytes: 10 * gb, fileSystem: "apfs"), VMStorage.Check(problem: nil, warnings: []))
        XCTAssertEqual(VMStorage.check(target: drive, defaultRoot: home, current: home, writable: true, freeBytes: 100 * gb, neededBytes: 10 * gb, fileSystem: "exfat").warnings, [.noSparseFiles("exfat")])
        XCTAssertEqual(VMStorage.check(target: drive, defaultRoot: home, current: home, writable: true, freeBytes: 10 * gb + 100, neededBytes: 10 * gb, fileSystem: "apfs").problem, .notEnoughSpace(needed: 11 * gb, free: 10 * gb + 100))
        XCTAssertEqual(VMStorage.check(target: drive, defaultRoot: home, current: home, writable: false, freeBytes: 100 * gb, neededBytes: gb, fileSystem: "apfs").problem, .notWritable)
        XCTAssertEqual(VMStorage.check(target: home.appendingPathComponent("vm/Dictator VM"), defaultRoot: home, current: home, writable: true, freeBytes: 100 * gb, neededBytes: gb, fileSystem: "apfs").problem, .insideDefault)
        XCTAssertEqual(VMStorage.check(target: drive, defaultRoot: home, current: drive, writable: true, freeBytes: 100 * gb, neededBytes: gb, fileSystem: "apfs").problem, .sameLocation)
        XCTAssertEqual(VMStorage.check(target: drive.appendingPathComponent("vm/Dictator VM"), defaultRoot: home, current: drive, writable: true, freeBytes: 100 * gb, neededBytes: gb, fileSystem: "apfs").problem, .nestedLocation)
        XCTAssertEqual(VMStorage.check(target: drive.deletingLastPathComponent(), defaultRoot: home, current: drive, writable: true, freeBytes: 100 * gb, neededBytes: gb, fileSystem: "apfs").problem, .nestedLocation)
        XCTAssertNil(VMStorage.check(target: home, defaultRoot: home, current: drive, writable: true, freeBytes: 100 * gb, neededBytes: gb, fileSystem: "apfs").problem, "moving back to this Mac is allowed")
    }

    func testAnUnpluggedDriveIsMissingButThisMacNeverIs() {
        let drive = URL(fileURLWithPath: "/Volumes/T7/Dictator VM")
        XCTAssertEqual(VMStorage.availability(location: nil) { _ in false }, .local)
        XCTAssertEqual(VMStorage.availability(location: drive) { _ in true }, .available(volume: "T7"))
        XCTAssertEqual(VMStorage.availability(location: drive) { $0 != "/Volumes/T7" }, .missing(volume: "T7"))
        XCTAssertEqual(VMStorage.availability(location: drive) { $0 == "/Volumes/T7" }, .missing(volume: "T7"))
        XCTAssertTrue(VMStorage.missingMessage(volume: "T7").contains("(T7) isn't connected"))
    }

    func testTheVMMovesToAFolderAndBackWithItsDiskStillSparse() throws {
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: secrets)
        harness.handlesSignals = false
        try HarnessConfig.default.save(to: paths.config)
        FileManager.default.createFile(atPath: paths.baseDisk.path, contents: nil)
        let handle = try FileHandle(forWritingTo: paths.baseDisk)
        try handle.write(contentsOf: Data(repeating: 7, count: 4096))
        try handle.truncate(atOffset: 256 * 1024 * 1024)
        try handle.close()
        try Data("console".utf8).write(to: paths.console)
        try Data("image".utf8).write(to: paths.imageArchive)
        let allocatedBefore = Harness.allocatedSize(paths.baseDisk)
        XCTAssertLessThan(allocatedBefore, 16 * 1024 * 1024)

        var reported: [Double] = []
        let moved = try harness.moveStorage(to: elsewhere) { reported.append($0) }.get()
        XCTAssertEqual(moved.path, elsewhere.appendingPathComponent("Dictator VM").path)
        XCTAssertEqual(paths.vm.path, moved.appendingPathComponent("vm").path)
        XCTAssertEqual(try harness.loadConfig().vmLocation, moved.path)
        XCTAssertEqual(HarnessPaths(root: root).storageRoot.path, moved.path, "a new start reads the location from the config")
        XCTAssertEqual(Harness.logicalSize(paths.baseDisk), 256 * 1024 * 1024)
        XCTAssertLessThan(Harness.allocatedSize(paths.baseDisk), 16 * 1024 * 1024, "the sparse disk stays sparse")
        XCTAssertEqual(try String(contentsOf: paths.console, encoding: .utf8), "console")
        XCTAssertEqual(try String(contentsOf: paths.imageArchive, encoding: .utf8), "image")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("vm").path), "the old copy is gone")
        XCTAssertEqual(reported.last, 1)
        XCTAssertTrue(paths.isProvisioned)

        guard case .failure = harness.moveStorage(to: elsewhere, progress: { _ in }) else {
            return XCTFail("moving to where it already is is refused")
        }
        _ = try harness.moveStorage(to: nil) { _ in }.get()
        XCTAssertEqual(paths.vm.path, root.appendingPathComponent("vm").path)
        XCTAssertEqual(try harness.loadConfig().vmLocation, "")
        XCTAssertEqual(Harness.logicalSize(paths.baseDisk), 256 * 1024 * 1024)
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.path), "the emptied drive folder is removed")
    }

    func testRemovingTheVMFreesItsFilesAndKeepsEverythingElse() throws {
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: secrets)
        harness.handlesSignals = false
        try HarnessConfig.default.save(to: paths.config)
        try Data(repeating: 7, count: 64 * 1024).write(to: paths.baseDisk)
        try Data(repeating: 1, count: 4096).write(to: paths.disk)
        try Data("image".utf8).write(to: paths.imageArchive)
        try Data("{}".utf8).write(to: paths.sessions)
        XCTAssertTrue(paths.isProvisioned)

        let freed = try harness.removeVM().get()
        XCTAssertGreaterThanOrEqual(freed, 64 * 1024)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.vm.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.cache.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.sessions.path), "agent sessions lived on the removed disk")
        XCTAssertFalse(paths.isProvisioned)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.config.path), "settings stay")
        XCTAssertEqual(try harness.removeVM().get(), 0, "removing again is harmless")
    }

    func testNothingStartsSetsUpOrUpdatesWhileTheVMIsBeingMoved() throws {
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: secrets)
        harness.handlesSignals = false
        try HarnessConfig.default.save(to: paths.config)
        harness.stateLock.lock()
        harness.storageMoving = true
        harness.stateLock.unlock()
        var started: Result<Void, Error>?
        harness.run(fresh: false) { started = $0 }
        guard case let .failure(error)? = started else {
            return XCTFail("the VM must not boot from a disk that is being copied")
        }
        XCTAssertEqual((error as? HarnessFailure)?.message, Harness.movingMessage)
        var provisioned: Result<Void, Error>?
        harness.provision(force: false) { provisioned = $0 }
        XCTAssertNotNil(provisioned.flatMap { if case .failure = $0 { return true } else { return nil } }, "setup waits too")
        XCTAssertFalse(harness.beginUpdate(), "and an agent update")
        harness.stateLock.lock()
        harness.storageMoving = false
        harness.updateRunning = true
        harness.stateLock.unlock()
        guard case .failure = harness.moveStorage(to: root.appendingPathComponent("elsewhere"), progress: { _ in }) else {
            return XCTFail("a move waits for a running update")
        }
        harness.endUpdate()
    }

    func testTheDriveGoingAwayAndComingBackMovesThePhase() throws {
        let location = elsewhere.appendingPathComponent("Dictator VM", isDirectory: true)
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
        var config = HarnessConfig.default
        config.vmLocation = location.path
        try config.save(to: root.appendingPathComponent("config.json"))
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: secrets)
        harness.handlesSignals = false
        XCTAssertNil(paths.storageProblem)
        try FileManager.default.removeItem(at: location)
        harness.noteStorageChanged()
        XCTAssertEqual(harness.phase, .failed)
        XCTAssertTrue(harness.phaseDetail.contains("isn't connected"), harness.phaseDetail)
        XCTAssertTrue(harness.incidents.needsAttention)
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
        harness.noteStorageChanged()
        XCTAssertEqual(harness.phase, .notProvisioned)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.vm.path), "the VM folders are recreated on the returning drive")
    }

    func testAMissingDriveStopsSetupInsteadOfBuildingANewVM() throws {
        var config = HarnessConfig.default
        config.vmLocation = "/Volumes/NoSuchDrive-\(UUID().uuidString.prefix(6))/Dictator VM"
        try config.save(to: root.appendingPathComponent("config.json"))
        let paths = HarnessPaths(root: root)
        let harness = try Harness(paths: paths, secrets: secrets)
        harness.handlesSignals = false
        XCTAssertNotNil(paths.storageProblem)
        var outcome: Result<Void, Error>?
        harness.provision(force: true) { outcome = $0 }
        guard case let .failure(error)? = outcome else {
            return XCTFail("setup must not start on a missing drive")
        }
        XCTAssertTrue("\(error)".contains("isn't connected"), "\(error)")
        XCTAssertEqual(harness.phase, .failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.vmLocation))
        var started: Result<Void, Error>?
        harness.run(fresh: false) { started = $0 }
        guard case .failure? = started else {
            return XCTFail("the VM must not start on a missing drive")
        }
    }
}
