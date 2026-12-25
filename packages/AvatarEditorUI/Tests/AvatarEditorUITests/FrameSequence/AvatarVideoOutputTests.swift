import Foundation
import PlatformServices
import XCTest
@testable import AvatarEditorUI

final class AvatarVideoOutputTests: XCTestCase {
    private var previous: PlatformServicing?

    override func setUp() {
        previous = Platform.current
        Platform.install(Platform.headless())
    }

    override func tearDown() {
        if let previous { Platform.install(previous) }
        previous = nil
    }

    func testExportIsRefusedWhenThePlatformHasNoEncoder() {
        XCTAssertThrowsError(try AvatarVideoExport(codec: "avc1"))
        XCTAssertThrowsError(try AvatarVideoExport(codec: "hvc1"))
    }

    func testUnknownCodecIsRefusedBeforeAnEncoderIsAsked() {
        var asked = 0
        Platform.install(Platform.headless(videoEncoder: { _ in
            asked += 1
            return nil
        }))
        XCTAssertThrowsError(try AvatarVideoExport(codec: "vp09"))
        XCTAssertEqual(asked, 0)
    }

    func testOutputKeepsItsFileOnSuccessAndAnswersOnce() throws {
        let output = AvatarVideoOutput()
        XCTAssertTrue(FileManager.default.createFile(atPath: output.path, contents: Data([1])))
        defer { try? FileManager.default.removeItem(atPath: output.path) }
        var answers: [String?] = []
        var stops = 0
        XCTAssertTrue(output.start { answers.append($0) })
        XCTAssertFalse(output.start { _ in XCTFail("started twice") })
        output.resolve(success: true) { stops += 1 }
        output.resolve(success: false) { stops += 1 }
        XCTAssertEqual(answers, [output.path])
        XCTAssertEqual(stops, 1)
        XCTAssertTrue(output.finished)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }

    func testOutputRemovesItsFileOnFailureAndWhenAbandoned() throws {
        let failed = AvatarVideoOutput()
        XCTAssertTrue(FileManager.default.createFile(atPath: failed.path, contents: Data([1])))
        var answers: [String?] = []
        XCTAssertTrue(failed.start { answers.append($0) })
        failed.resolve(success: false) {}
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(answers[0])
        XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))

        var abandonedPath = ""
        do {
            let abandoned = AvatarVideoOutput()
            abandonedPath = abandoned.path
            XCTAssertTrue(FileManager.default.createFile(atPath: abandonedPath, contents: Data([1])))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: abandonedPath))
    }
}
