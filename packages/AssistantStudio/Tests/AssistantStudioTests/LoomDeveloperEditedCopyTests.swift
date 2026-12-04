import AssistantStudioLab
import Foundation
import XCTest
@testable import AssistantStudio

final class LoomDeveloperEditedCopyTests: XCTestCase {
    private func projects() throws -> LoomDeveloperProjects {
        StudioLabEnvironment.installFixtureMetadata()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return LoomDeveloperProjects(root: root)
    }

    private let manifest = Data(#"{"format":1,"id":"org.example.timer","name":"Timer","author":"Example","version":"1.2.0","minimumEngineVersion":"1.0.0","documents":{"main":"documents/main.loom"},"extensions":[],"permissions":[]}"#.utf8)

    func testTheCopyKeepsThePluginIdAndTheOriginalBytes() throws {
        let projects = try projects()
        let source = Data("Text(\"Timer\")\n".utf8)
        let project = try projects.createEditedCopy(named: "Timer", files: ["plugin.json": manifest, "documents/main.loom": source])
        XCTAssertEqual(project.pluginID, "org.example.timer")
        XCTAssertEqual(project.name, "Timer")
        XCTAssertEqual(project.folder.lastPathComponent, "timer-edited")
        XCTAssertEqual(try projects.files(project.key), ["plugin.json": manifest, "documents/main.loom": source])
        let second = try projects.createEditedCopy(named: "Timer", files: ["plugin.json": manifest])
        XCTAssertEqual(second.folder.lastPathComponent, "timer-edited-2")
    }

    func testFilesLoomDeveloperCanNotEditFailClosed() throws {
        let projects = try projects()
        XCTAssertThrowsError(try projects.createEditedCopy(named: "Timer", files: ["plugin.json": manifest, "assets/alarm.mp3": Data([1])])) {
            XCTAssertTrue("\($0)".contains("assets/alarm.mp3"), "\($0)")
        }
        XCTAssertThrowsError(try projects.createEditedCopy(named: "Timer", files: ["documents/main.loom": Data()]))
        XCTAssertTrue(projects.list().isEmpty)
    }
}
