import Foundation
import XCTest
@testable import HLSStreaming

final class HLSNativePartFileTests: XCTestCase {
    func testPartMatchesBothRangesAndReplacesAnExistingFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("part.mp4")
        let header = Data([9, 8, 7, 6]).dropFirst()
        for count in [0, 1, 1024 * 1024 - 1, 1024 * 1024, 1024 * 1024 + 1] {
            let segment = Data(repeating: 28, count: count + 4).dropFirst(4)
            for initialization in [header, Data()] {
                try writeHLSNativePart(initialization: initialization, segment: segment, to: url)
                XCTAssertEqual(try Data(contentsOf: url), initialization + segment)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                try writeHLSNativePart(initialization: initialization, segment: segment, to: url)
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
                try FileManager.default.removeItem(at: url)
            }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testConcurrentWritersPublishCompleteParts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("part.mp4")
        let segments = [Data(repeating: 1, count: 1048576), Data(repeating: 2, count: 1048576)]
        let headers = [Data([3]), Data([4])]
        let expected = zip(headers, segments).map { $0 + $1 }
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            do {
                try writeHLSNativePart(initialization: headers[index], segment: segments[index], to: url)
                XCTAssertTrue(expected.contains(try Data(contentsOf: url)))
            } catch {
                XCTFail(String(describing: error))
            }
        }
        XCTAssertTrue(expected.contains(try Data(contentsOf: url)))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["part.mp4"])
    }

    func testWriteFailurePreservesTheDestinationAndCleansItsDirectory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = directory.appendingPathComponent("part.mp4")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = url.appendingPathComponent("marker")
        try Data([1, 2, 3]).write(to: marker)
        XCTAssertThrowsError(try writeHLSNativePart(initialization: Data([1]), segment: Data(repeating: 2, count: 1048576), to: url))
        XCTAssertEqual(try Data(contentsOf: marker), Data([1, 2, 3]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["part.mp4"])
    }
}
