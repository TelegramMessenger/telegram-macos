import Foundation
import XCTest
@testable import DocumentXPC

final class DocumentPoisonBuildTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("document-poison-build-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testPoisonSurvivesRelaunchesOfTheSameBuild() throws {
        let file = try folder().appendingPathComponent("poison-v1.bin")
        let key = Data(repeating: 7, count: 32)
        var policy = DocumentFailurePolicy(file: file, build: "283550")
        policy.record(key)
        XCTAssertTrue(DocumentFailurePolicy(file: file, build: "283550").contains(key))
    }

    func testAnUpdateGivesQuarantinedInputsAnotherChance() throws {
        let file = try folder().appendingPathComponent("poison-v1.bin")
        let key = Data(repeating: 9, count: 32)
        var policy = DocumentFailurePolicy(file: file, build: "283549")
        policy.record(key)
        let updated = DocumentFailurePolicy(file: file, build: "283550")
        XCTAssertFalse(updated.contains(key))
        XCTAssertFalse(updated.hasAnyPoison)
        var again = DocumentFailurePolicy(file: file, build: "283550")
        again.record(key)
        XCTAssertTrue(DocumentFailurePolicy(file: file, build: "283550").contains(key), "a payload that fails again in the new build is quarantined again")
    }

    func testLegacyPoisonFileIsMigratedOnceAndForgottenAfterAnUpdate() throws {
        let file = try folder().appendingPathComponent("poison-v1.bin")
        let key = Data(repeating: 5, count: 32)
        try (Data([0]) + key).write(to: file)
        XCTAssertTrue(DocumentFailurePolicy(file: file, build: "283550").contains(key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(DocumentFailurePolicy(file: file, build: "283550").contains(key))
        let updated = DocumentFailurePolicy(file: file, build: "283551")
        XCTAssertFalse(updated.contains(key))
        XCTAssertFalse(updated.hasAnyPoison)
    }

    func testLegacyPoisonFileStaysWhileTheStoreIsUnavailable() throws {
        let directory = try folder()
        let file = directory.appendingPathComponent("poison-v1.bin")
        let key = Data(repeating: 6, count: 32)
        try (Data([0]) + key).write(to: file)
        try FileManager.default.createDirectory(at: file.appendingPathExtension("sqlite3"), withIntermediateDirectories: true)
        XCTAssertTrue(DocumentFailurePolicy(file: file, build: "283550").contains(key))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
}
