import CryptoKit
import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import XCTest
import LoomAssetServer
@_spi(LoomPluginTools) @testable import LoomPlugins

final class PluginArchiveTests: XCTestCase {
    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }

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
        XCTAssertThrowsError(try LoomPluginArchive.make(files.merging(["documents/oversized.loom": Data(repeating: 65, count: 65_537)]) { $1 }))
        XCTAssertThrowsError(try LoomPluginArchive.make(files.merging(["documents/compiled.loom": Data([76, 79, 79, 77, 0])]) { $1 }))
    }

    func testTheSigningHookSignsTheDigestAndTheVerifierChecksIt() throws {
        guard #available(macOS 10.15, *) else { return }
        let key = Curve25519.Signing.PrivateKey()
        let export = try LoomPluginArchive.export(files: files, sign: { LoomPluginSignature(keyID: "k", signature: try key.signature(for: $0)) },
                                                  verifier: LoomPluginPackage.ed25519(keys: ["k": key.publicKey]), compile: compile)
        XCTAssertNotNil(export.signer)
        XCTAssertThrowsError(try LoomPluginPackage(archive: export.archive, compile: compile), "a signed package needs a trusted verifier")
        let other = Curve25519.Signing.PrivateKey()
        XCTAssertThrowsError(try LoomPluginArchive.export(files: files, sign: { LoomPluginSignature(keyID: "k", signature: try other.signature(for: $0)) },
                                                          verifier: LoomPluginPackage.ed25519(keys: ["k": key.publicKey]), compile: compile))
    }
}
