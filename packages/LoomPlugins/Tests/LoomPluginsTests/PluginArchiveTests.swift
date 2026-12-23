import CryptoKit
import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import XCTest
import LoomAssetServer
@_spi(LoomPluginTools) @testable import LoomPlugins

final class PluginArchiveTests: PluginArchiveTestCase {
    let files: [String: Data] = [
        "plugin.json": Data(#"{"format": 1, "id": "org.example.archive", "name": "Archive", "version": "1.2.3", "author": "Example", "minimumEngineVersion": "1.0.0", "documents": {"main": "documents/main.loom"}, "permissions": [], "extensions": [{"id": "about", "point": "settings", "document": "main", "title": "About"}], "networkAllowlist": []}"#.utf8),
        "documents/main.loom": Data(#"Text("Привет").padding(12)"#.utf8),
        "l10n/en.json": Data(#"{"hello": "Hello"}"#.utf8)
    ]

    func compile(_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver) throws -> Document {
        try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: sourceID)
    }

    func testTheWriterProducesArchivesTheStrictReaderAccepts() throws {
        let archive = try LoomPluginArchive.make(files)
        XCTAssertEqual(LoomPluginPackage.sha256Hex(archive), "e5242c4c0d0911111f0783cb792b7e7a3993ab9b128b3ca3829d5d00af9fb852")
        XCTAssertEqual(LoomPluginPackage.hash(files), "42083e0ccbb94e5195f96e2430e6f13345a8ec8aa26914a72265a99b88c6c0b7")
        XCTAssertEqual(try LoomAssetArchiveParser.files(archive), files)
        XCTAssertThrowsError(try LoomPluginArchive.make(files.merging(["tests/main.test.loom": Data()]) { $1 }), "tests are not package members")
        XCTAssertThrowsError(try LoomPluginArchive.make([:]))
    }

    func testExportAddsTheIntegrityHashAndReadsBack() throws {
        let export = try LoomPluginArchive.export(files: files, compile: compile)
        XCTAssertEqual(export.digest, LoomPluginPackage.hash(files))
        XCTAssertEqual(export.files["integrity.sha256"], Data((export.digest + "\n").utf8))
        let package = try LoomPluginPackage(archive: export.archive, compile: compile)
        XCTAssertEqual(package.manifest.id, "org.example.archive")
        XCTAssertEqual(package.digest, export.digest)
        XCTAssertNil(export.signer)
        var broken = try LoomAssetArchiveParser.files(export.archive)
        broken["documents/main.loom"] = Data(#"Text("changed")"#.utf8)
        XCTAssertThrowsError(try LoomPluginPackage(files: broken, compile: compile))
    }

    func testExportOmitsCompiledMembersAndRejectsOversizedOrBinarySource() throws {
        let export = try LoomPluginArchive.export(files: files.merging(["documents/compiled.loomb": Data([0, 255])]) { $1 }, compile: compile)
        XCTAssertNil(export.files["documents/compiled.loomb"])
        XCTAssertThrowsError(try LoomPluginArchive.make(files.merging(["documents/oversized.loom": Data(repeating: 65, count: LoomPluginPackage.maxSource + 1)]) { $1 }))
        XCTAssertThrowsError(try LoomPluginArchive.make(files.merging(["documents/compiled.loom": Data([76, 79, 79, 77, 0])]) { $1 }))
    }

    func testSourcesOverSixtyFourKiBTravelOnlyWithEngineOneEight() throws {
        let module = Data(("func pad() = \"" + String(repeating: "x", count: 100 << 10) + "\"").utf8)
        let old = files.merging(["documents/pad.loom": module]) { $1 }
        XCTAssertThrowsError(try LoomPluginArchive.export(files: old, compile: compile)) { error in
            XCTAssertTrue(error.localizedDescription.contains("documents/pad.loom is"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("\"minimumEngineVersion\": \"1.8.0\""), error.localizedDescription)
        }
        var current = old
        current["plugin.json"] = Data(String(decoding: old["plugin.json"]!, as: UTF8.self).replacingOccurrences(of: "\"minimumEngineVersion\": \"1.0.0\"", with: "\"minimumEngineVersion\": \"1.8.0\"").utf8)
        let export = try LoomPluginArchive.export(files: current, compile: compile)
        XCTAssertEqual(try LoomAssetArchiveParser.files(export.archive)["documents/pad.loom"], module)
        let package = try LoomPluginPackage(archive: export.archive, compile: compile)
        XCTAssertEqual(package.budget, .doubled)
        XCTAssertEqual(package.files["documents/pad.loom"]?.count, module.count)
        XCTAssertThrowsError(try LoomPluginPackage(archive: LoomPluginArchive.make(old), compile: compile))
    }

    func testTheSigningHookSignsTheDigestAndTheVerifierChecksIt() throws {
        guard #available(macOS 10.15, *) else { return }
        let key = Curve25519.Signing.PrivateKey()
        let export = try LoomPluginArchive.export(files: files, sign: { LoomPluginSignature(keyID: "k", signature: try key.signature(for: $0)) },
                                                  verifier: LoomPluginPackage.ed25519(keys: ["k": key.publicKey.rawRepresentation]), compile: compile)
        XCTAssertNotNil(export.signer)
        XCTAssertThrowsError(try LoomPluginPackage(archive: export.archive, compile: compile), "a signed package needs a trusted verifier")
        let other = Curve25519.Signing.PrivateKey()
        XCTAssertThrowsError(try LoomPluginArchive.export(files: files, sign: { LoomPluginSignature(keyID: "k", signature: try other.signature(for: $0)) },
                                                          verifier: LoomPluginPackage.ed25519(keys: ["k": key.publicKey.rawRepresentation]), compile: compile))
    }
}
