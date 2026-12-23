#if os(macOS)
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools

final class TelegramHostProfileExportTests: XCTestCase {
    func testExportedTelegramProfileReproducesTheRegistryAndTheCompiledScreens() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-telegram-profile-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try LoomHostProfileFile.write(.telegram, to: folder)
        let loaded = try LoomHostProfileFile.load(folder)
        XCTAssertEqual(loaded.prelude, LoomPrelude.telegram)
        XCTAssertEqual(loaded.preludeDocs, LoomPrelude.docs)
        let original = LoomTelegramLibraries.registry()
        let restored = loaded.libraries()
        XCTAssertEqual(Set(restored.libraries.keys), Set(original.libraries.keys))
        for (name, library) in original.libraries {
            XCTAssertEqual(restored.libraries[name], library, name)
        }
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        for screen in ["SettingsUI/Sources/SettingsUI/Loom/settings.about.loom", "SettingsUI/Sources/SettingsUI/Loom/settings.accent_color.loom"] {
            let file = packages.appendingPathComponent(screen).standardizedFileURL.resolvingSymlinksInPath()
            let source = try String(contentsOf: file, encoding: .utf8)
            let modules = LoomScreenBuild.moduleFiles(root: file.deletingLastPathComponent())
            let expected = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app, modules: modules, sourceID: file.path).encoded()
            XCTAssertEqual(try LoomCompiler.compile(source, prelude: loaded.prelude, libraries: loaded.libraries(), trust: .app, modules: modules, sourceID: file.path).encoded(), expected, screen)
        }
    }
}
#endif
