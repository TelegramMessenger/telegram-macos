import Dispatch
import Foundation
@testable import PlatformServices
import XCTest
#if os(Windows)
import WinSDK
#endif

final class PlatformDirectoryObservationTests: XCTestCase {
    private let files = Platform.headless().regularFiles
    private let queue = DispatchQueue(label: "PlatformDirectoryObservationTests")
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var folder: URL { root.appendingPathComponent("folder", isDirectory: true) }
    private var reports: [Bool] = []

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testNewRemovedAndRenamedEntriesAreReportedOnTheQueue() throws {
        let observation = try observe(includingItself: false)
        let first = folder.appendingPathComponent("first"), second = folder.appendingPathComponent("second"), outside = root.appendingPathComponent("outside")
        let changes: [() throws -> Void] = [
            { try Data([1]).write(to: first) },
            { try FileManager.default.moveItem(at: first, to: second) },
            { try FileManager.default.moveItem(at: second, to: outside) },
            { try FileManager.default.moveItem(at: outside, to: first) },
            { try FileManager.default.removeItem(at: first) },
            { try FileManager.default.createDirectory(at: second, withIntermediateDirectories: false) },
            { try FileManager.default.removeItem(at: second) },
        ]
        for (index, change) in changes.enumerated() {
            XCTAssertEqual(try reports(after: change).first, false, "\(index)")
        }
        withExtendedLifetime(observation) {}
    }

    func testAChangeInsideAnEntryOrBesideTheFolderIsNotReported() throws {
        let file = folder.appendingPathComponent("file"), subfolder = folder.appendingPathComponent("subfolder", isDirectory: true)
        try Data([1]).write(to: file)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
        let observation = try observe(includingItself: true)
        XCTAssertEqual(try reports(within: 0.2) {
            let handle = try FileHandle(forWritingTo: file)
            handle.write(Data([2, 3]))
            handle.closeFile()
            try Data([1]).write(to: subfolder.appendingPathComponent("inner"))
            try Data([1]).write(to: root.appendingPathComponent("beside"))
        }, [])
        withExtendedLifetime(observation) {}
    }

    func testTheFolderItselfIsReportedOnlyWhenAskedFor() throws {
        let moved = root.appendingPathComponent("moved", isDirectory: true)
        let entries = try observe(includingItself: false)
        XCTAssertEqual(try reports(within: 0.2) {
            try FileManager.default.moveItem(at: folder, to: moved)
            try FileManager.default.moveItem(at: moved, to: folder)
        }, [])
        entries.cancel()
        let everything = try observe(includingItself: true)
        XCTAssertEqual(try reports { try FileManager.default.moveItem(at: folder, to: moved) }.last, false)
        XCTAssertEqual(try reports { try FileManager.default.removeItem(at: moved) }.last, true)
        withExtendedLifetime(everything) {}
    }

    func testAFolderThatIsMadeAgainAtOnceIsReportedAsGone() throws {
        for _ in 0..<20 {
            let observation = try observe(includingItself: true)
            XCTAssertEqual(try reports {
                try FileManager.default.removeItem(at: folder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            }.last, true)
            observation.cancel()
        }
    }

    func testARemovedFolderWhoseFileIsStillOpenIsReportedAsGone() throws {
        let file = folder.appendingPathComponent("file")
        try Data([1]).write(to: file)
        let handle = try FileHandle(forReadingFrom: file)
        defer { handle.closeFile() }
        let observation = try observe(includingItself: true)
        XCTAssertEqual(try reports { try FileManager.default.removeItem(at: folder) }.last, true)
        withExtendedLifetime(observation) {}
    }

    func testACancelledOrDroppedObservationIsSilent() throws {
        try observe(includingItself: true).cancel()
        _ = try observe(includingItself: true)
        XCTAssertEqual(try reports(within: 0.2) { try Data([1]).write(to: folder.appendingPathComponent("file")) }, [])
        XCTAssertNil(files.observeDirectory(root.appendingPathComponent("missing").path, queue: queue) { _ in XCTFail() })
    }

    func testAFolderThatIsMovedElsewhereIsStillObserved() throws {
        let other = root.appendingPathComponent("other", isDirectory: true), moved = other.appendingPathComponent("папка", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        let observation = try observe(includingItself: true)
        XCTAssertEqual(try reports { try FileManager.default.moveItem(at: folder, to: moved) }.last, false)
        XCTAssertEqual(try reports { try Data([1]).write(to: moved.appendingPathComponent("file")) }.last, false)
        XCTAssertEqual(try reports { try FileManager.default.moveItem(at: moved, to: other.appendingPathComponent("again")) }.last, false)
        XCTAssertEqual(try reports { try FileManager.default.removeItem(at: other) }.last, true)
        withExtendedLifetime(observation) {}
    }

    func testEntriesRemovedTogetherWithTheFolderAreReportedByABusyComputer() throws {
        try Data([1]).write(to: folder.appendingPathComponent("file"))
        var silent = Set(0..<60)
        let observations = try silent.map { index in
            try XCTUnwrap(files.observeDirectory(folder.path, queue: queue) { _ in silent.remove(index) })
        }
        let end = DispatchTime.now() + 0.5
        for _ in 0..<ProcessInfo.processInfo.activeProcessorCount * 2 {
            Thread.detachNewThread { while DispatchTime.now() < end {} }
        }
        Thread.sleep(forTimeInterval: 0.1)
        try FileManager.default.removeItem(at: folder)
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, queue.sync(execute: { !silent.isEmpty }) { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(queue.sync { silent }, [])
        observations.forEach { $0.cancel() }
    }

    func testChangesThatWaitForTheQueueAreJoinedAndDroppedWhenCancelled() throws {
        for isCancelled in [false, true] {
            let observation = try observe(includingItself: true), opened = DispatchSemaphore(value: 0)
            queue.async { opened.wait() }
            for index in 0..<1000 { try Data().write(to: folder.appendingPathComponent("\(isCancelled)\(index)")) }
            Thread.sleep(forTimeInterval: 0.1)
            if isCancelled { observation.cancel() }
            opened.signal()
            Thread.sleep(forTimeInterval: 0.2)
            let count = queue.sync { reports.count }
            XCTAssertTrue(isCancelled ? count == 0 : 1..<100 ~= count, "\(count)")
            observation.cancel()
            queue.sync { reports = [] }
        }
    }

    func testAnObservationCancelledByItsOwnReportStaysSilent() throws {
        var observation: PlatformObservation?, count = 0
        observation = files.observeDirectory(folder.path, includingItself: true, queue: queue) { _ in
            count += 1
            observation?.cancel()
        }
        for index in 0..<50 { try Data([1]).write(to: folder.appendingPathComponent("\(index)")) }
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(queue.sync { count }, 1)
    }

    #if os(Windows)
    func testAFolderWithALongPathIsObserved() throws {
        var path = folder.path
        for _ in 0..<8 {
            path += "/" + String(repeating: "я", count: 50)
            XCTAssertTrue(files.createPrivateDirectory(path))
        }
        for includingItself in [false, true] {
            let observation = try XCTUnwrap(files.observeDirectory(path, includingItself: includingItself, queue: queue) { [weak self] in self?.reports.append($0) })
            XCTAssertEqual(try reports { XCTAssertTrue(files.createPrivateDirectory(path + "/\(includingItself)")) }.first, false)
            observation.cancel()
        }
    }

    func testOnlySoManyFoldersAreObservedAtOnce() throws {
        var observations = (0..<200).compactMap { _ in files.observeDirectory(folder.path, queue: queue) { _ in } }
        XCTAssertEqual(observations.count, 128)
        observations.removeLast()
        XCTAssertNotNil(files.observeDirectory(folder.path, queue: queue) { _ in })
    }
    #endif

    #if os(Linux) || os(Windows)
    func testEveryDescriptorIsClosed() throws {
        #if os(Windows)
        let spare = 20
        func descriptors() throws -> Int {
            var count: DWORD = 0
            XCTAssertTrue(GetProcessHandleCount(GetCurrentProcess(), &count))
            return Int(count)
        }
        #else
        let spare = 2
        func descriptors() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd").count }
        #endif
        let file = root.appendingPathComponent("file")
        try Data([1]).write(to: file)
        let limit = try descriptors() + spare
        for round in 0..<50 {
            try observe(includingItself: true).cancel()
            XCTAssertNil(files.observeDirectory(file.path, queue: queue) { _ in XCTFail() })
            let deadline = Date().addingTimeInterval(5)
            while try descriptors() > limit {
                guard Date() < deadline else { return XCTFail("\(round)") }
                Thread.sleep(forTimeInterval: 0.001)
            }
        }
    }
    #endif

    func testDirectoryEntryAndSearchPatternHelpers() {
        XCTAssertTrue(PlatformRegularFiles.isDotDirectoryEntry(0, 0, 0))
        XCTAssertTrue(PlatformRegularFiles.isDotDirectoryEntry(0x2e, 0, 0))
        XCTAssertTrue(PlatformRegularFiles.isDotDirectoryEntry(0x2e, 0x2e, 0))
        XCTAssertFalse(PlatformRegularFiles.isDotDirectoryEntry(0x2e, 0x61, 0))
        XCTAssertFalse(PlatformRegularFiles.isDotDirectoryEntry(0x2e, 0x2e, 0x61))
        XCTAssertFalse(PlatformRegularFiles.isDotDirectoryEntry(0x2e, 0x2e, 0x2e))
        XCTAssertFalse(PlatformRegularFiles.isDotDirectoryEntry(0x61, 0, 0))
        XCTAssertNil(PlatformRegularFiles.directorySearchPattern([]))
        XCTAssertEqual(PlatformRegularFiles.directorySearchPattern(Array(#"\\?\C:\"#.utf16)), Array(#"\\?\C:\*"#.utf16) + [0])
        XCTAssertEqual(PlatformRegularFiles.directorySearchPattern(Array(#"\\?\C:\folder"#.utf16)), Array(#"\\?\C:\folder\*"#.utf16) + [0])
    }

    func testTruncatedInotifyEventStopsWithoutOutOfBoundsRead() {
        func appendLE(_ value: UInt32, to bytes: inout [UInt8]) {
            for shift in [0, 8, 16, 24] { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
        }
        var bytes: [UInt8] = []
        appendLE(2, to: &bytes); appendLE(0x100, to: &bytes); appendLE(0, to: &bytes); appendLE(0, to: &bytes)
        appendLE(1, to: &bytes); appendLE(0x200, to: &bytes); appendLE(0, to: &bytes); appendLE(64, to: &bytes)
        let truncated = PlatformRegularFiles.parseInotifyEvents(bytes, count: bytes.count, headerSize: 16, parent: 1, directory: 2, name: Array("folder".utf8), ignoredMask: 0x8000, overflowMask: 0x4000)
        XCTAssertEqual(truncated.isChanged, true)
        XCTAssertEqual(truncated.isGone, false)
        var overflowing: [UInt8] = []
        appendLE(1, to: &overflowing); appendLE(0x200, to: &overflowing); appendLE(0, to: &overflowing); appendLE(UInt32.max, to: &overflowing)
        let badLength = PlatformRegularFiles.parseInotifyEvents(overflowing, count: overflowing.count, headerSize: 16, parent: 1, directory: 2, name: Array("folder".utf8), ignoredMask: 0x8000, overflowMask: 0x4000)
        XCTAssertEqual(badLength.isChanged, false)
        XCTAssertEqual(badLength.isGone, false)
    }

    private func observe(includingItself: Bool) throws -> PlatformObservation {
        try XCTUnwrap(files.observeDirectory(folder.path, includingItself: includingItself, queue: queue) { [weak self, queue] isGone in
            dispatchPrecondition(condition: .onQueue(queue))
            self?.reports.append(isGone)
        })
    }

    private func reports(within seconds: TimeInterval? = nil, after change: () throws -> Void) throws -> [Bool] {
        queue.sync { reports = [] }
        try change()
        let deadline = Date().addingTimeInterval(seconds ?? 5)
        var count = 0, quiet = 0
        while Date() < deadline, seconds != nil || quiet < 5 {
            Thread.sleep(forTimeInterval: 0.01)
            let now = queue.sync { reports.count }
            quiet = now > 0 && now == count ? quiet + 1 : 0
            count = now
        }
        return queue.sync { reports }
    }
}
