import XCTest
@testable import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import LoomCompiler

final class LoomDerivedEnvironmentTests: XCTestCase {
    func testADerivedEnvironmentKeepsTheOverridePolicy() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-derived-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let signer = LoomOverrideSigner { Data(repeating: 7, count: 32) }
        let base = LoomUIEnvironment(overrides: directory, signer: signer, requireSignatures: true, overrideTrust: .user) { LoomUIContext(theme: .light, localize: { $0 }) }
        var builds = 0
        let derived = base.derived {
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
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-derived-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("Text(\"forged\")".utf8).write(to: directory.appendingPathComponent("demo.screen.loom"))
        let signer = LoomOverrideSigner { Data(repeating: 7, count: 32) }
        let base = LoomUIEnvironment(overrides: directory, signer: signer, requireSignatures: true, overrideTrust: .user) { LoomUIContext(theme: .light, localize: { $0 }) }
        let derived = base.derived { base.context }
        let binary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/InputDataUI/Loom/input.options.loomb")
        let bundled = try Document(data: try LoomScreenBuild.binary(at: binary, profile: .telegram))
        let (document, origin) = derived.resolver.resolve(id: "demo.screen", bundled: bundled)
        XCTAssertEqual(document, bundled)
        guard case .rejectedOverride = origin else { return XCTFail("an unsigned override is rejected, got \(origin)") }
    }
}
