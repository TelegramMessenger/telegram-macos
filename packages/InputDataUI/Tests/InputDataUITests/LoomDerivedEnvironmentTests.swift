import XCTest
@testable import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import LoomCompiler

final class LoomDerivedEnvironmentTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-derived-\(UUID().uuidString)/screens")
    private let signer = LoomOverrideSigner { Data(repeating: 7, count: 32) }
    private lazy var base = LoomUIEnvironment(overrides: directory, signer: signer, requireSignatures: true, overrideTrust: .user) { LoomUIContext(theme: .light, localize: { $0 }) }

    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

    #if !canImport(Darwin)
    func testEditsTheReadingCannotSeeAreReportedAndAFolderThatTakesThePlaceIsRead() throws {
        let screen = directory.appendingPathComponent("demo.screen.loom")
        let reported = DispatchSemaphore(value: 0)
        let watcher = LoomOverrideWatcher.shared(directory)
        let subscription = watcher.subscribe(id: "demo.screen") { reported.signal() }
        _ = base
        watcher.flush()
        for edit in 1...3 {
            try Data("Text(\"\(edit)\")".utf8).write(to: screen)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: screen.path)
            XCTAssertEqual(reported.wait(timeout: .now() + 10), .success, "edit \(edit)")
        }
        try FileManager.default.moveItem(at: directory, to: directory.appendingPathExtension("renamed"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        XCTAssertEqual(reported.wait(timeout: .now() + 10), .success)
        try Data("Text(\"new\")".utf8).write(to: screen)
        XCTAssertEqual(reported.wait(timeout: .now() + 10), .success)
        withExtendedLifetime(subscription) {}
    }

    func testALinkedFolderIsLeftToTheReading() throws {
        _ = base
        LoomOverrideWatcher.shared(directory).flush()
        let link = directory.appendingPathExtension("link")
        try XCTSkipIf((try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory)) == nil, "This account can't create links")
        XCTAssertEqual([directory, link].map { LoomOverrideWatcher.observeDirectory?($0.path, .main) { _ in } != nil }, [true, false])
    }
    #endif

    func testADerivedEnvironmentKeepsTheOverridePolicy() {
        var builds = 0
        let derived = base.derived { [base] in
            builds += 1
            var context = base.context
            context.theme.colors["accent"] = LoomColor(red: 1, green: 0, blue: 0, alpha: 1)
            return context
        }
        XCTAssertEqual(derived.resolver.directory, directory)
        XCTAssertTrue(derived.resolver.signer === signer)
        XCTAssertTrue(derived.resolver.requireSignatures)
        XCTAssertEqual(derived.resolver.overrideTrust, .user)
        XCTAssertEqual(builds, 1)
        XCTAssertEqual(derived.context.theme.colors["accent"], LoomColor(red: 1, green: 0, blue: 0, alpha: 1))
    }

    func testADerivedEnvironmentRejectsAnUnsignedOverride() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("Text(\"forged\")".utf8).write(to: directory.appendingPathComponent("demo.screen.loom"))
        let derived = base.derived { [base] in base.context }
        let binary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/InputDataUI/Loom/input.options.loomb")
        let bundled = try Document(data: try LoomScreenBuild.binary(at: binary, profile: .telegram))
        let (document, origin) = derived.resolver.resolve(id: "demo.screen", bundled: bundled)
        XCTAssertEqual(document, bundled)
        guard case .rejectedOverride = origin else { return XCTFail("an unsigned override is rejected, got \(origin)") }
    }
}
