import Dispatch
import Foundation
import PlatformServices
import XCTest
#if os(Windows)
import WinSDK
#endif

final class PlatformDirectoryObservationTests: FolderTestCase {
    private let files = Platform.headless().regularFiles, manager = FileManager.default
    private let queue = DispatchQueue(label: "PlatformDirectoryObservationTests")
    private var folder: URL { root.appendingPathComponent("folder", isDirectory: true) }
    private var file: URL { folder.appendingPathComponent("file") }
    private var observation: PlatformObservation?
    private var reports: [Bool] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { observation = nil; try super.tearDownWithError() }

    func testNewRemovedAndRenamedEntriesAreReportedOnTheQueue() throws {
        observation = try observe(includingItself: false)
        let manager = self.manager, first = folder.appendingPathComponent("first"), second = folder.appendingPathComponent("second"), outside = root.appendingPathComponent("outside")
        let changes: [() throws -> Void] = [
            { try Data([1]).write(to: first) }, { try manager.moveItem(at: first, to: second) }, { try manager.moveItem(at: second, to: outside) },
            { try manager.moveItem(at: outside, to: first) }, { try manager.removeItem(at: first) },
            { try manager.createDirectory(at: second, withIntermediateDirectories: false) }, { try manager.removeItem(at: second) },
        ]
        for (index, change) in changes.enumerated() { XCTAssertEqual(try reports(after: change).first, false, "\(index)") }
    }

    func testAChangeInsideAnEntryOrBesideTheFolderIsNotReported() throws {
        let subfolder = folder.appendingPathComponent("subfolder", isDirectory: true)
        try Data([1]).write(to: file)
        try manager.createDirectory(at: subfolder, withIntermediateDirectories: false)
        observation = try observe(includingItself: true)
        XCTAssertEqual(try reports(within: 0.2) {
            let handle = try FileHandle(forWritingTo: file)
            handle.write(Data([2, 3]))
            handle.closeFile()
            try Data([1]).write(to: subfolder.appendingPathComponent("inner"))
            try Data([1]).write(to: root.appendingPathComponent("beside"))
        }, [])
    }

    func testTheFolderItselfIsReportedOnlyWhenAskedFor() throws {
        let moved = root.appendingPathComponent("moved", isDirectory: true)
        let entries = try observe(includingItself: false)
        XCTAssertEqual(try reports(within: 0.2) {
            try manager.moveItem(at: folder, to: moved)
            try manager.moveItem(at: moved, to: folder)
        }, [])
        entries.cancel()
        observation = try observe(includingItself: true)
        XCTAssertEqual(try reports { try manager.moveItem(at: folder, to: moved) }.last, false)
        XCTAssertEqual(try reports { try manager.removeItem(at: moved) }.last, true)
    }

    func testAFolderThatIsMadeAgainAtOnceIsReportedAsGone() throws {
        for _ in 0..<20 {
            let observation = try observe(includingItself: true)
            XCTAssertEqual(try reports {
                try manager.removeItem(at: folder)
                try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            }.last, true)
            observation.cancel()
        }
    }

    func testARemovedFolderWhoseFileIsStillOpenIsReportedAsGone() throws {
        try Data([1]).write(to: file)
        let handle = try FileHandle(forReadingFrom: file)
        defer { handle.closeFile() }
        observation = try observe(includingItself: true)
        XCTAssertEqual(try reports { try manager.removeItem(at: folder) }.last, true)
    }

    func testACancelledOrDroppedObservationIsSilent() throws {
        try observe(includingItself: true).cancel()
        _ = try observe(includingItself: true)
        XCTAssertEqual(try reports(within: 0.2) { try Data([1]).write(to: file) }, [])
        XCTAssertNil(files.observeDirectory(root.appendingPathComponent("missing").path, queue: queue) { _ in XCTFail() })
    }

    func testAFolderThatIsMovedElsewhereIsStillObserved() throws {
        let other = root.appendingPathComponent("other", isDirectory: true), moved = other.appendingPathComponent("папка", isDirectory: true)
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        observation = try observe(includingItself: true)
        XCTAssertEqual(try reports { try manager.moveItem(at: folder, to: moved) }.last, false)
        XCTAssertEqual(try reports { try Data([1]).write(to: moved.appendingPathComponent("file")) }.last, false)
        XCTAssertEqual(try reports { try manager.moveItem(at: moved, to: other.appendingPathComponent("again")) }.last, false)
        XCTAssertEqual(try reports { try manager.removeItem(at: other) }.last, true)
    }

    func testEntriesRemovedTogetherWithTheFolderAreReportedByABusyComputer() throws {
        try Data([1]).write(to: file)
        var silent = Set(0..<60)
        let observations = try silent.map { index in try XCTUnwrap(files.observeDirectory(folder.path, queue: queue) { _ in silent.remove(index) }) }
        let end = DispatchTime.now() + 0.5
        for _ in 0..<ProcessInfo.processInfo.activeProcessorCount * 2 { Thread.detachNewThread { while DispatchTime.now() < end {} } }
        Thread.sleep(forTimeInterval: 0.1)
        try manager.removeItem(at: folder)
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

    #if os(Linux)
    func testRepeatedSlashesBeforeNonASCIINameDoNotCrash() throws {
        let target = root.appendingPathComponent("é", isDirectory: true), slashed = root.path + "//é"
        XCTAssertNil(files.observeDirectory(slashed, includingItself: true, queue: queue) { _ in XCTFail() })
        try manager.createDirectory(at: target, withIntermediateDirectories: false)
        observation = try XCTUnwrap(files.observeDirectory(slashed, includingItself: true, queue: queue) { [weak self] in self?.reports.append($0) })
        XCTAssertEqual(try reports { try manager.removeItem(at: target) }.last, true)
    }
    #endif

    #if os(Linux) || os(Windows)
    func testAFileWrittenInPlaceIsReportedWhenAskedFor() throws {
        observation = try observe(includingItself: false, includingFileWrites: true)
        for byte in [1, 2, 3] as [UInt8] { XCTAssertEqual(try reports { try Data([byte]).write(to: file) }.last, false) }
    }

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

    private func observe(includingItself: Bool, includingFileWrites: Bool = false) throws -> PlatformObservation {
        try XCTUnwrap(files.observeDirectory(folder.path, includingItself: includingItself, includingFileWrites: includingFileWrites, queue: queue) { [weak self, queue] isGone in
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
