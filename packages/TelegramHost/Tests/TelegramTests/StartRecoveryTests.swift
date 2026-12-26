import BuildConfig
import FeatureScreensUI
import Foundation
import InputDataUI
import LoomSignalBridge
import LoomUI
import PlatformServices
import TelegramCore
@testable import TelegramStart
import XCTest

final class StartRecoveryTests: XCTestCase {
    private static var started: [(TelegramStart, Logger)] = []
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("recovery-" + UUID().uuidString)
    private var warnings: [String] = []
    private var marker: URL { root.appendingPathComponent("crashhandler-signal") }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func start(own: Bool = true, seconds: Int = 3) throws -> TelegramStart {
        let signal = own ? marker : root.appendingPathComponent("temp/app/crashhandler-signal")
        try FileManager.default.createDirectory(at: signal.deletingLastPathComponent(), withIntermediateDirectories: true)
        if own { try Data().write(to: root.appendingPathComponent("telegram.folder")) }
        try Data("11 \(seconds)\nbundle 7\n".utf8).write(to: signal)
        let start = try TelegramStart(folder: root, size: TelegramStart.size, isDark: true) { [weak self] in self?.warnings.append($0) }
        Self.started.append((start, .shared))
        XCTAssertFalse(FileManager.default.fileExists(atPath: signal.path))
        return start
    }

    private func recovery(_ start: TelegramStart) throws -> (String) -> Void {
        XCTAssertNil(start.app)
        let recovery = try XCTUnwrap(start.recovery), emit = try XCTUnwrap(recovery.content.onEmit)
        XCTAssertTrue(recovery.content.window === start.window)
        XCTAssertEqual(recovery.content.frame, CGRect(x: (TelegramStart.size.width - 420) / 2, y: 0, width: 420, height: TelegramStart.size.height))
        return { emit($0, []) }
    }

    func testAResetNeedsTheSecondAnswerAndMarksOnlyTheLockedFolder() throws {
        let start = try start(), answer = try recovery(start)
        for event in ["confirmReset", "reset", "confirmCancel", "confirmReset"] { answer(event) }
        XCTAssertFalse(isLocalWipePending(rootPath: root.path))
        XCTAssertNil(start.app)
        XCTAssertNotNil(start.recovery)
        answer("reset")
        XCTAssertFalse(isLocalWipePending(rootPath: root.path))
        answer("confirmReset")
        XCTAssertTrue(isLocalWipePending(rootPath: root.path))
        XCTAssertNil(start.app)
        XCTAssertNil(start.window.closeInterceptor)
    }

    func testContinueOpensTheAppAndKeepsTheFolder() throws {
        let start = try start(), answer = try recovery(start), content = start.recovery?.content
        answer("secondary")
        XCTAssertNotNil(start.app)
        XCTAssertNil(start.recovery)
        XCTAssertNil(content?.superview)
        XCTAssertNil(start.window.closeInterceptor)
        XCTAssertFalse(isLocalWipePending(rootPath: root.path))
        try Data("11 3\n".utf8).write(to: marker)
        start.finish()
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testAFolderOfSomebodyElseIsNeverReset() throws {
        let note = root.appendingPathComponent("crashhandler/note")
        try FileManager.default.createDirectory(at: note.deletingLastPathComponent(), withIntermediateDirectories: true)
        for file in [note, marker] { try Data("keep".utf8).write(to: file) }
        let start = try start(own: false), answer = try recovery(start)
        answer("reset")
        answer("confirmReset")
        XCTAssertFalse(isLocalWipePending(rootPath: root.path))
        XCTAssertNotNil(start.app)
        XCTAssertTrue(warnings.contains { $0.contains("can't be reset") }, "\(warnings)")
        start.finish()
        for file in [note, marker] { XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8)) }
    }

    func testALateCrashOpensTheAppAtOnce() throws {
        let start = try start(seconds: 15)
        XCTAssertNil(start.recovery)
        XCTAssertNotNil(start.app)
        XCTAssertTrue(warnings.contains { $0.contains("signal 11 after 15.0 s") }, "\(warnings)")
    }

    func testABlockedWebsiteIsExplainedBeforeAnAccountIsOpen() throws {
        let settings = UserDefaults.settings, keys = ["lockdown_mode_enabled", "lockdown_mode_rule_links"]
        settings.set(true, forKey: keys[0])
        settings.set("never", forKey: keys[1])
        defer { keys.forEach(settings.removeObject) }
        let start = try start(), answer = try recovery(start)
        answer("external")
        XCTAssertEqual(LoomModals.controllers(in: start.window).count, 1)
    }
}
