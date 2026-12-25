#if !os(Windows)
import Dispatch
import Foundation
import PlatformServices
import XCTest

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

    #if os(Linux)
    func testEveryDescriptorIsClosed() throws {
        func descriptors() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd").count }
        let file = root.appendingPathComponent("file")
        try Data([1]).write(to: file)
        let limit = try descriptors() + 2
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
#endif
