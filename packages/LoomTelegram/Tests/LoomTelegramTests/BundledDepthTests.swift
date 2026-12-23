import Foundation
import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

#if os(Linux) || os(Windows)
func metalToolchainError(for file: URL) -> String {
    "\(file.path): error: Embedding Metal shaders requires the macOS Metal toolchain"
}
#endif

final class BundledDepthTests: XCTestCase {
    func testEveryBundledFolderBuildsAndDecodesWithBundledLimits() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let packages = root.appendingPathComponent("packages")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("loom-bundled-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let libraries = LoomTelegramLibraries.registry()
        var folders: [URL] = []
        for package in try FileManager.default.contentsOfDirectory(at: packages, includingPropertiesForKeys: nil) {
            let sources = package.appendingPathComponent("Sources")
            for candidate in [sources.appendingPathComponent("Loom")] + ((try? FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)) ?? []).map({ $0.appendingPathComponent("Loom") }) {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory), isDirectory.boolValue { folders.append(candidate) }
            }
        }
        var checked = 0
        var failures: [String] = []
        for (index, folder) in folders.enumerated() {
            let output = scratch.appendingPathComponent("\(index)/Loom")
            var diagnostics: [String] = []
            let result = LoomScreenBuild.buildFolder(source: folder, output: output, cache: scratch.appendingPathComponent("\(index)/cache"), identity: "test", prelude: { prelude }, libraries: { libraries }, log: { diagnostics.append($0) })
            var expected: [String] = []
            #if os(Linux) || os(Windows)
            if !result.ok {
                let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
                for name in names where LoomScreenBuild.isCompiled(name) && !result.compiled.contains(name) {
                    let file = folder.appendingPathComponent(name)
                    let document = try compileFeatureLoom(file, libraries: libraries)
                    let bundled = try Document(data: document.encoded(), limits: .bundled)
                    XCTAssertFalse(LoomShaderCode.shaders(in: bundled.meta).isEmpty, name)
                    expected.append(metalToolchainError(for: file))
                }
            }
            #endif
            XCTAssertEqual(result.ok, expected.isEmpty, folder.path)
            XCTAssertEqual(diagnostics, expected, folder.path)
            for file in try FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil) where file.pathExtension == "loomb" {
                do {
                    _ = try Document(data: Data(contentsOf: file), limits: .bundled)
                } catch {
                    failures.append("\(folder.lastPathComponent)/\(file.lastPathComponent): \(error)")
                }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 400)
        XCTAssertTrue(failures.isEmpty, "bundled documents that do not build or that the app cannot decode:\n" + failures.joined(separator: "\n"))
    }
}
